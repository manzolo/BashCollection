#!/bin/bash
# ssh-manager with a server that is really there: this machine, on two ports.
#
# disks:
#
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
TOOL=${TOOL:-$SRC/network/ssh-manager/ssh-manager.sh}
CONF=/home/lab/.config/manzolo/ssh-manager/config.json UI_USER=lab
section "the servers"
useradd -m -s /bin/bash far; echo far:far-pass | chpasswd; echo 'here is far' > /home/far/note; chown far /home/far/note
printf 'PasswordAuthentication yes\nPort 22\nPort 2222\nGatewayPorts no\n' > /etc/ssh/sshd_config.d/00-lab.conf; systemctl disable -q --now ssh.socket 2>/dev/null; systemctl enable -q ssh 2>/dev/null; systemctl restart ssh; sleep 1
runuser -l lab -c 'mkdir -p -m 700 ~/.ssh; ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519; (ssh-keyscan 127.0.0.1; ssh-keyscan -p 2222 127.0.0.1; ssh-keyscan localhost; ssh-keyscan -p 2222 localhost) 2>/dev/null > ~/.ssh/known_hosts'
ss -tln | grep -q ':2222 '; result "(the server listens on 2222)" $?
mkdir -p /srv/web; echo "page of far" > /srv/web/index.html; (cd /srv/web && setsid python3 -m http.server 8088 --bind 127.0.0.1 >/dev/null 2>&1 &)
mv /usr/bin/fzf /usr/bin/fzf.off    # first with its own menus
sshm() { as_lab bash "$TOOL" "$@"; }
menu() { ui sshm "bash $TOOL"; see "Select an option" 20; }
out() { see "Select an option" && pick "Exit"; is "$1: it ends well" "$(ended)" 0; }
add() {    # NAME HOST USER PORT DESCRIPTION ALIAS JUMP OPTIONS
    see "Select an option" && pick "Add server" && see "Server name:" && line "$1"; see "Server address" && line "$2"; see "Username:" && line "$3"; see "SSH port:" && line "$4"
    see "Description" && line "$5"; see "SSH alias" && line "$6"; see "Jump host" && line "$7"; see "Custom SSH options" && line "$8"
}
section "the menu: adding, editing, removing"
menu; add "Far away" 127.0.0.1 far 2222 'the "far" one' "" "" "-o LogLevel=ERROR"; see "as favorite" && yes; see "added successfully" && keys Enter
add "Jumping" localhost far 2222 "" "" "lab@127.0.0.1:22" ""; see "as favorite" && no; see "added successfully" && keys Enter
see "Select an option" && pick "Add server" && see "Server name:" && line "Far away"; see "already exists"; result "a name that is taken is refused" $?; keys Enter
add "Far, the other door" 127.0.0.1 far 22 "" "" "" ""; see "as favorite" && no; see "added successfully"; result "the same host and user on another port is another server" $?; keys Enter
add "Twice" 127.0.0.1 far 2222 "" "" "" ""; see "already exists"; result "the same host, user and port is refused" $?; keys Enter
see "Select an option" && pick "Remove server" && see "Select server to remove" && pick "Far, the other door" && see "sure you want" && yes; see "removed successfully" && keys Enter
add bad 10.0.0.1 u 99999 "" "" "" ""; see "between 1 and 65535"; result "a port that cannot be is refused" $?; keys Enter
add evil 10.0.0.2 u 22 "" "" "" '-o ProxyCommand=$(id)'; see "Invalid SSH Options"; result "options with shell in them are refused" $?; keys Enter
see "Select an option" && pick "Remove server" && see "Select server to remove" && pick "Example Server" && see "sure you want" && yes; see "removed successfully" && keys Enter
see "Select an option" && pick "Edit server" && see "Select server to edit" && pick "Jumping"; see "Server name:" && line Jump; see "Server address" && keys Enter; see "Username:" && keys Enter; see "SSH port:" && keys Enter; see "Description" && line "through lab"; see "SSH alias" && keys Enter; see "Jump host" && keys Enter; see "Custom SSH options" && keys Enter; see "as favorite" && no; see "edited successfully" && keys Enter
see "Select an option" && pick "Server information" && see 'the "far" one'; result "information" $?; keys Enter; out edit
is "the configuration" "$(jq -c '[.servers[]|[.name,.host,.user,.port,.description,.jump_host,.ssh_options,.favorite]]' $CONF)" '[["Far away","127.0.0.1","far",2222,"the \"far\" one",null,"-o LogLevel=ERROR",true],["Jump","localhost","far",2222,"through lab","lab@127.0.0.1:22",null,null]]'
is "it is only of its owner" "$(stat -c %a $CONF) $(stat -c %a "$(ls $CONF.backup* | head -1)")" "600 600"
for n in $(seq 30); do touch "$CONF.backup-200001010000$n"; done; chown lab "$CONF".backup-*
sshm list < /dev/null | grep -q '^Far away .*far@127.0.0.1:2222'; result "list" $?

tidy() { is "old copies of the configuration are thrown away" "$(( $(ls "$CONF".backup-* | wc -l) <= 20 ))" 1; }
section "the key, the shell, the files"
menu; pick "Copy SSH key" && see "Select a server" && pick "Far away"; see "assword" 20 && line far-pass; see "copied successfully" 20; result "the key is copied" $?; keys Enter; see "Select a server" && pick "Back to main"
grep -qF "$(cat /home/lab/.ssh/id_ed25519.pub)" /home/far/.ssh/authorized_keys 2>/dev/null; result "and is on the server" $?
[ -s /home/far/.ssh/authorized_keys ] || { mkdir -p -m 700 /home/far/.ssh; cp /home/lab/.ssh/id_ed25519.pub /home/far/.ssh/authorized_keys; chown -R far /home/far/.ssh; }
cp /home/lab/.ssh/id_ed25519.pub /home/lab/.ssh/authorized_keys; chown lab /home/lab/.ssh/authorized_keys
for s in "Far away" "Jump"; do see "Select an option" && pick "Connect via SSH" && see "Select a server" && pick "$s ("; see 'far@' 20; line 'echo "I am $(whoami) $(cat note)"'; see "I am far here is far"; result "$s: a shell" $?; line exit; see "terminated successfully"; result "$s: it says it went well" $?; keys Enter; see "Select a server" && pick "Back to main"; done
see "Select an option" && pick "Connect via SSH" && see "Select a server" && pick "Far away"; see 'far@' 20; line 'false'; line exit; see "SSH connection terminated"; ! screen | grep -q "Error during"; result "a shell whose last command failed is not an error of the connection" $?; keys Enter; see "Select a server" && pick "Back to main"
see "Select an option" && pick "Connect via SFTP" && see "Select a server" && pick "Far away"; see 'sftp>' 20; line 'get note /tmp/got'; sleep 1; line bye; see "SFTP session terminated"; is "a file by SFTP" "$(cat /tmp/got 2>/dev/null)" "here is far"; keys Enter; see "Select a server" && pick "Back to main"
see "Select an option" && pick "Browse with MC" && see "Select a server" && pick "Far away"; see "mounted successfully" 20; sleep 4; m=$(findmnt -rno TARGET -t fuse.sshfs); is "the remote files under MC" "$(sudo -u lab cat "$m/home/far/note" 2>/dev/null)" "here is far"; keys F10; sleep 1; screen | grep -qi "really want" && keys Enter; sleep 3; is "and nothing stays mounted" "$(findmnt -rno TARGET -t fuse.sshfs; ls -d /tmp/sshfs-* 2>/dev/null)" ""; screen | grep -q "Select a server" || keys Enter; see "Select a server" && pick "Test connect" && see "Select server to test" && pick "Far away"; see "authentication test passed" 20; result "the test of the connection" $?; keys Enter; see "Select a server" && pick "Back to main"; out use
sshm far < /dev/null 2>&1 | head -40 > /tmp/o; grep -q "Far away" /tmp/o; result "by part of its name, from the command line" $?; sshm zzz < /dev/null >/dev/null 2>&1; is "a name that is not there" $? 1

section "tunnels"
tunnel() {    # NAME SERVER KIND ANSWERS...
    local n=$1 s=$2 k=$3 a; shift 3; see "Manage SSH tunnels" && pick "Add port forward" && see "Select server for" && pick "$s" && see "Select port forwarding type" && pick "$k" && see "profile name" && line "$n"
    for a; do see "${a%%=*}" && line "${a#*=}"; done; see "auto-reconnect" && no; see "added successfully" && keys Enter
}
run_tunnel() { see "Manage SSH tunnels" && pick "Start tunnel" && see "Select port forward to start" && pick "$1 @"; see "Port forward started" 20; result "$1: it starts" $?; sleep 0.5; screen > "$SCREENS/tunnel-$1.txt"; keys Enter; }
menu; pick "Port Forwarding"; tunnel web "Far away" "Local Forward" "Local port=18088" "Remote host=127.0.0.1" "Remote port=8088" "Description="
tunnel back "Far away" "Remote Forward" "Remote port=19088" "Local host=127.0.0.1" "Local port=8088" "Description="; tunnel back2 "Far away" "Remote Forward" "Remote port=19089" "Local host=127.0.0.1" "Local port=8088" "Description="
tunnel socks "Far away" "SOCKS" "SOCKS proxy=11080" "Description="
for t in web back back2 socks; do run_tunnel $t; done
is "local" "$(curl -s -m 5 http://127.0.0.1:18088/)" "page of far"; is "remote" "$(curl -s -m 5 http://127.0.0.1:19088/)" "page of far"; is "remote, the second" "$(curl -s -m 5 http://127.0.0.1:19089/)" "page of far"; is "SOCKS" "$(curl -s -m 5 -x socks5h://127.0.0.1:11080 http://127.0.0.1:8088/)" "page of far"
P=/home/lab/.config/manzolo/ssh-manager/portforwards/active_pids; is "each tunnel has a process of its own" "$(cut -d: -f3 $P | sort -u | wc -l)" 4
grep -q 'remote: *127.0.0.1:19088' "$SCREENS/tunnel-back.txt"; result "it says where the remote one is" $? "$(grep Exposed "$SCREENS/tunnel-back.txt")"
# what is not of ssh-manager: an editor whose command line looks like a tunnel, and a tunnel opened by hand
runuser -u lab -- bash -c 'exec -a "vim notes-ssh -N -L" sleep 900 &'; runuser -l lab --session-command 'ssh -N -f -L 18099:127.0.0.1:8088 -p 2222 far@127.0.0.1'; sleep 1
is "(a tunnel opened by hand works)" "$(curl -s -m 5 http://127.0.0.1:18099/)" "page of far"
see "Manage SSH tunnels" && pick "Stop tunnel" && see "Select tunnel to stop" && pick "back2 @"; see "stopped: back2"; result "one is stopped" $?; keys Enter; sleep 0.5
is "and only that one" "$(curl -s -m 5 http://127.0.0.1:19088/)|$(curl -s -m 5 http://127.0.0.1:19089/)" "page of far|"
see "Manage SSH tunnels" && pick "Show active" && see "web @"; result "the others are in the list" $?; keys Enter; see "Manage SSH tunnels" && pick "Stop tunnel" && see "Select tunnel to stop" && screen > "$SCREENS/tunnel-stop.txt"; grep -q "Not started here" "$SCREENS/tunnel-stop.txt"; result "the tunnel opened by hand is shown as not started here" $?
is "and is the only one shown so" "$(grep -c 'Not started here' "$SCREENS/tunnel-stop.txt")" 1
pick "Stop all the tunnels started"; see "All port forwards stopped"; keys Enter; sleep 0.5
is "all those of ssh-manager are stopped" "$(ss -tln | grep -cE ':(18088|11080) ')$(curl -s -m 3 http://127.0.0.1:19088/)" 0; pgrep -f '^vim notes-ssh' >/dev/null; result "a program that is not a tunnel is left alone" $?
is "the tunnel opened by hand still works" "$(curl -s -m 5 http://127.0.0.1:18099/)" "page of far"
see "Manage SSH tunnels" && pick "Back to main"; out tunnels; tidy

section "profiles"
printf 'Host box\n  HostName 127.0.0.1\n  User lab\n  Port 2222\nHost *.example\n  User x\n' > /home/lab/.ssh/config; chown lab /home/lab/.ssh/config; chmod 600 /home/lab/.ssh/config
menu; pick "Profile Toolkit" && see "Profiles, health" && pick "Import from" && see "Select SSH aliases" && keys Space && keys Enter; see "Imported: 1"; result "import from the configuration of ssh" $?; keys Enter
see "Profiles, health" && pick "Export profiles"; see "exported to"; keys Enter; see "Profiles, health" && pick "Toggle favorite" && see "Select a server" && pick "box"; see "added to favorites"; result "favourite" $?; keys Enter
see "Profiles, health" && pick "Health checks" && see "Select check scope" && pick "All servers"; see "All health checks passed" 40; result "the health of all" $?; keys Enter; see "Profiles, health" && pick "Back to main"; out profiles
e=$(ls /home/lab/.config/manzolo/ssh-manager/exports/*.conf); is "the export is one that ssh reads" "$(ssh -G -F "$e" far-away | awk '$1 ~ /^(hostname|user|port)$/ { print $2 }' | sort | tr '\n' ' ')" "127.0.0.1 2222 far "
UI_USER=lab ui sshm "bash $TOOL box"; see "lab@" 20; line 'echo "at $(whoami)"'; see "at lab"; result "by its alias" $?; line exit; sleep 1; keys Enter; is "it ends well" "$(ended)" 0
mv /usr/bin/fzf.off /usr/bin/fzf; menu; pick "Connect via SSH"; see "ssh >" 15; text far; keys Enter; see 'far@' 20; result "chosen with fzf" $?; line exit; sleep 1; keys Enter; see "ssh >" && keys Escape; out fzf
finish
