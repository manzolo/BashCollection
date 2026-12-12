#!/usr/bin/env bash
# Three throw-away SSH servers for the ssh-manager clip, as containers on the recording VM:
# web-01.lab, db-01.lab, backup.lab (user admin, key of the VM's demo user). Runs ON the VM.
# Usage: ssh-servers.sh up | down
set -euo pipefail
NET=demo-lab
declare -A IP=([web-01]=172.30.0.11 [db-01]=172.30.0.12 [backup]=172.30.0.13)

down() {
    for n in "${!IP[@]}"; do sudo docker rm -f "$n" >/dev/null 2>&1 || true; done
    sudo docker network rm "$NET" >/dev/null 2>&1 || true
    sudo sed -i '/ # demo-lab$/d' /etc/hosts
}

up() {
    sudo -u demo bash -c '[ -f ~/.ssh/id_ed25519 ] || { mkdir -p ~/.ssh && chmod 700 ~/.ssh && ssh-keygen -q -t ed25519 -N "" -C demo@lab -f ~/.ssh/id_ed25519; }'
    local dir; dir=$(mktemp -d)
    sudo cat /home/demo/.ssh/id_ed25519.pub > "$dir/authorized_keys"
    cat > "$dir/Dockerfile" <<'DOCKER'
FROM debian:12-slim
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends openssh-server openssh-sftp-server procps >/dev/null \
 && rm -rf /var/lib/apt/lists/* && mkdir -p /run/sshd \
 && useradd -m -s /bin/bash admin && mkdir -p /home/admin/.ssh /srv/www/site /srv/www/logs \
 && printf '<h1>It works</h1>\n' > /srv/www/site/index.html && printf 'body { font-family: sans-serif }\n' > /srv/www/site/style.css \
 && printf 'GET / 200\nGET /style.css 200\n' > /srv/www/logs/access.log && chown -R admin: /srv/www \
 && printf 'PS1="\\[\\e[1;33m\\]\\u@\\h\\[\\e[0m\\]:\\w\\$ "\ncd /srv/www\n' >> /home/admin/.bashrc
COPY authorized_keys /home/admin/.ssh/authorized_keys
RUN chown -R admin: /home/admin/.ssh && chmod 700 /home/admin/.ssh && chmod 600 /home/admin/.ssh/authorized_keys
CMD ["/usr/sbin/sshd", "-D", "-e"]
DOCKER
    sudo docker build -q -t demo-sshd "$dir" >/dev/null
    rm -rf "$dir"
    down
    sudo docker network create --subnet 172.30.0.0/24 "$NET" >/dev/null
    for n in "${!IP[@]}"; do
        sudo docker run -d --name "$n" --hostname "$n" --network "$NET" --ip "${IP[$n]}" demo-sshd >/dev/null
        echo "${IP[$n]} $n.lab # demo-lab" | sudo tee -a /etc/hosts >/dev/null
    done
    sleep 2
    sudo -u demo bash -c 'rm -f ~/.ssh/known_hosts; for h in web-01 db-01 backup; do ssh-keyscan -T 5 $h.lab 2>/dev/null >> ~/.ssh/known_hosts; done'
    sudo -u demo ssh -o BatchMode=yes admin@web-01.lab 'hostname; ls /srv/www'
}

case "${1:-}" in up) up ;; down) down ;; *) echo "usage: $0 up|down" >&2; exit 2 ;; esac
