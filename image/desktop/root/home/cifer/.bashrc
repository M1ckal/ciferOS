[ -z "$PS1" ] && return
unset HISTFILE
PS1='\[\e]0;Terminal\a\]\[\e[1m\]\w\[\e[0m\] \[\e[38;5;202m\]›\[\e[0m\] '
alias ls='ls --color=auto' ll='ls -lah' grep='grep --color=auto'
alias ssh='torsocks ssh' leaktest='/usr/lib/cifer/leaktest.py'
[ -f /usr/share/bash-completion/bash_completion ] && . /usr/share/bash-completion/bash_completion
if [ -z "$CIFER_SAID" ]; then
  export CIFER_SAID=1
  printf '\e[1mThis computer has no network card.\e[0m\n\e[38;5;245mcurl and ssh go through Tor. Type leaktest to try and get out another way.\nWhat you want to keep belongs in the Vault folder.\e[0m\n\n'
fi
