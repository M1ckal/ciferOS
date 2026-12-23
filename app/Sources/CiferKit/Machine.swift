import Foundation
import Virtualization

/// Everything a machine is allowed to have. What is not listed here does not exist inside it.
public struct MachineSpec {
    public enum Network {
        case none
        /// Apple's NAT. Only the gateway ever gets this.
        case nat
        /// One end of a private cable, used by the tests to put a fake internet behind the real gateway.
        case cable(FileHandle)
    }
    public struct Share {
        public var tag: String, url: URL, readOnly: Bool
        public init(tag: String, url: URL, readOnly: Bool) { self.tag = tag; self.url = url; self.readOnly = readOnly }
    }

    public var name: String
    public var kernel: URL
    public var initramfs: URL
    public var commandLine: String
    public var cpus: Int
    public var memory: UInt64
    public var network: Network = .none
    public var readOnlyDisks: [URL] = []
    public var shares: [Share] = []
    public var display: CGSize?
    public var speaker = false
    public var console: FileHandle?

    public init(name: String, kernel: URL, initramfs: URL, commandLine: String, cpus: Int, memory: UInt64) {
        self.name = name; self.kernel = kernel; self.initramfs = initramfs
        self.commandLine = commandLine; self.cpus = cpus; self.memory = memory
    }

    func configuration() throws -> VZVirtualMachineConfiguration {
        let c = VZVirtualMachineConfiguration()
        let boot = VZLinuxBootLoader(kernelURL: kernel)
        boot.initialRamdiskURL = initramfs
        boot.commandLine = commandLine
        c.bootLoader = boot
        c.platform = VZGenericPlatformConfiguration()
        c.cpuCount = min(max(cpus, VZVirtualMachineConfiguration.minimumAllowedCPUCount), VZVirtualMachineConfiguration.maximumAllowedCPUCount)
        c.memorySize = min(max(memory, VZVirtualMachineConfiguration.minimumAllowedMemorySize), VZVirtualMachineConfiguration.maximumAllowedMemorySize)
        c.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]
        c.socketDevices = [VZVirtioSocketDeviceConfiguration()]

        switch network {
        case .none: break
        case .nat:
            let card = VZVirtioNetworkDeviceConfiguration()
            card.attachment = VZNATNetworkDeviceAttachment()
            card.macAddress = .randomLocallyAdministered()
            c.networkDevices = [card]
        case .cable(let end):
            let card = VZVirtioNetworkDeviceConfiguration()
            card.attachment = VZFileHandleNetworkDeviceAttachment(fileHandle: end)
            card.macAddress = .randomLocallyAdministered()
            c.networkDevices = [card]
        }
        c.storageDevices = try readOnlyDisks.map {
            VZVirtioBlockDeviceConfiguration(attachment: try VZDiskImageStorageDeviceAttachment(url: $0, readOnly: true))
        }
        c.directorySharingDevices = shares.map {
            let d = VZVirtioFileSystemDeviceConfiguration(tag: $0.tag)
            d.share = VZSingleDirectoryShare(directory: VZSharedDirectory(url: $0.url, readOnly: $0.readOnly))
            return d
        }
        if let display {
            let gpu = VZVirtioGraphicsDeviceConfiguration()
            gpu.scanouts = [VZVirtioGraphicsScanoutConfiguration(widthInPixels: Int(display.width), heightInPixels: Int(display.height))]
            c.graphicsDevices = [gpu]
            c.keyboards = [VZUSBKeyboardConfiguration()]
            c.pointingDevices = [VZUSBScreenCoordinatePointingDeviceConfiguration()]
        }
        if speaker {
            // Sound comes out. There is no input stream, so there is no microphone to turn on.
            let sound = VZVirtioSoundDeviceConfiguration()
            let out = VZVirtioSoundDeviceOutputStreamConfiguration()
            out.sink = VZHostAudioOutputStreamSink()
            sound.streams = [out]
            c.audioDevices = [sound]
        }
        if let console {
            let port = VZVirtioConsoleDeviceSerialPortConfiguration()
            port.attachment = VZFileHandleSerialPortAttachment(fileHandleForReading: nil, fileHandleForWriting: console)
            c.serialPorts = [port]
        }
        try c.validate()
        return c
    }
}

/// What a running machine really has, read back from the hypervisor's own configuration.
/// The interface shows these numbers, so they cannot drift from the truth.
public struct Hardware: Equatable {
    public let networkCards, writableDisks, readOnlyDisks, sharedFolders, microphones, clipboards, cameras: Int

    init(_ c: VZVirtualMachineConfiguration) {
        networkCards = c.networkDevices.count
        let writable = c.storageDevices.filter { !(($0.attachment as? VZDiskImageStorageDeviceAttachment)?.isReadOnly ?? false) }.count
        writableDisks = writable
        readOnlyDisks = c.storageDevices.count - writable
        sharedFolders = c.directorySharingDevices.count
        microphones = c.audioDevices.compactMap { $0 as? VZVirtioSoundDeviceConfiguration }
            .flatMap(\.streams).filter { $0 is VZVirtioSoundDeviceInputStreamConfiguration }.count
        clipboards = c.consoleDevices.compactMap { $0 as? VZVirtioConsoleDeviceConfiguration }
            .filter { d in (0..<Int(d.ports.maximumPortCount)).contains { d.ports[$0]?.attachment is VZSpiceAgentPortAttachment } }.count
        // A camera could only arrive as a USB device handed over by the Mac.
        cameras = c.usbControllers.flatMap(\.usbDevices).count
    }
}

@MainActor
public final class Machine: NSObject, @preconcurrency VZVirtualMachineDelegate {
    public let spec: MachineSpec
    public let hardware: Hardware
    public let vm: VZVirtualMachine
    public var onStop: ((Error?) -> Void)?
    private var listeners: [UInt32: Listener] = [:]

    public var isRunning: Bool { vm.state == .running }

    public init(_ spec: MachineSpec) throws {
        self.spec = spec
        let c = try spec.configuration()
        hardware = Hardware(c)
        vm = VZVirtualMachine(configuration: c)
        super.init()
        vm.delegate = self
    }

    public func start() async throws { try await vm.start() }

    /// Pulls the plug. Memory goes back to the Mac and nothing was ever saved.
    public func cutPower() async {
        guard vm.canStop else { return }
        try? await vm.stop()
    }

    public func guestDidStop(_ virtualMachine: VZVirtualMachine) { onStop?(nil) }
    public func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) { onStop?(error) }

    // MARK: - Wires

    private var socket: VZVirtioSocketDevice { vm.socketDevices[0] as! VZVirtioSocketDevice }

    /// Opens a wire from the Mac to a service inside the machine.
    public func connect(_ port: UInt32) async throws -> Wire {
        let connection: VZVirtioSocketConnection = try await withCheckedThrowingContinuation { done in
            socket.connect(toPort: port) { done.resume(with: $0) }
        }
        return try Wire(connection)
    }

    /// Waits until a service inside the machine answers.
    public func reach(_ port: UInt32, within seconds: Double) async throws -> Wire {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            do { return try await connect(port) } catch {
                if Date() > deadline || vm.state != .running { throw error }
                try await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    /// Lets the machine open wires to the Mac on this port, and only on this port.
    public func accept(_ port: UInt32, _ handler: @escaping (Wire) -> Void) {
        let l = Listener(handler)
        listeners[port] = l
        socket.setSocketListener(l.listener, forPort: port)
    }

    private final class Listener: NSObject, VZVirtioSocketListenerDelegate {
        let listener = VZVirtioSocketListener()
        let handler: (Wire) -> Void
        init(_ handler: @escaping (Wire) -> Void) {
            self.handler = handler
            super.init()
            listener.delegate = self
        }
        func listener(_ listener: VZVirtioSocketListener, shouldAcceptNewConnection connection: VZVirtioSocketConnection,
                      from socketDevice: VZVirtioSocketDevice) -> Bool {
            guard let wire = try? Wire(connection) else { return false }
            handler(wire)
            return true
        }
    }
}
