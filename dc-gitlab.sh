#!/bin/bash
# GDK Classroom — Student Container Manager
# Usage:
#   manage.sh add       <number> <port>   e.g. manage.sh add 01 2200
#   manage.sh remove    <number>
#   manage.sh start     <number>
#   manage.sh stop      <number>
#   manage.sh list
#   manage.sh setup-all <count>           e.g. manage.sh setup-all 20
#   manage.sh rekey     <number>          revoke old key, issue new one

IMAGE="registry.gitlab.com/gitlab-org/gitlab-development-kit/gitlab-gdk-in-a-box:latest"
DATA_DIR="/opt/gdk/student-data"
KEY_DIR="/opt/gdk/student-keys"

cmd=$1; num=$2; arg3=$3

case "$cmd" in

  add)
    [ -z "$num" ] || [ -z "$arg3" ] && echo "Usage: manage.sh add <number> <port>" && exit 1
    port=$arg3
    name="student-${num}"
    preview_port=$((port - 2200 + 3000))

    mkdir -p "${DATA_DIR}/${name}" "${KEY_DIR}"

    docker run -d \
      --name "$name" \
      --hostname "gdk.local" \
      --restart no \
      -p "${port}:2022" \
      -p "${preview_port}:3333" \
      "$IMAGE"

    docker exec -u root "student-${num}" bash -c "apt-get update -q && apt-get install -y vim nano -q" 2>/dev/null
    docker exec -u root "$name" apt-get install -y vim nano

    sleep 5

    ssh-keygen -t ed25519 -f "${KEY_DIR}/${name}" -N "" -C "${name}-gdk" -q

    docker exec "$name" bash -c "
      mkdir -p /home/gdk/.ssh &&
      echo $(cat ${KEY_DIR}/${name}.pub) >> /home/gdk/.ssh/authorized_keys &&
      chmod 700 /home/gdk/.ssh &&
      chmod 600 /home/gdk/.ssh/authorized_keys &&
      chown -R gdk:gdk /home/gdk/.ssh
    "

    echo "✓ ${name} ready"
    echo "  Port       : ${port}"
    echo "  Preview    : http://VM_IP:${preview_port}"
    echo "  Key file   : ${KEY_DIR}/${name}"
    echo "  SSH command: ssh gdk@VM_IP -p ${port} -i ~/.ssh/${name}"
    ;;

  setup-all)
    count=${num:-3}
    for i in $(seq -w 1 $count); do
      port=$((2199 + 10#$i))
      echo "=== Setting up student-${i} on port ${port} ==="
      bash $0 add "$i" "$port"
    done
    echo ""
    echo "✓ All ${count} student environments ready."
    ;;

  remove)
    docker stop  "student-${num}" 2>/dev/null || true
    docker rm    "student-${num}" 2>/dev/null || true
    echo "✓ student-${num} removed. Data kept at ${DATA_DIR}/student-${num}"
    ;;

  start)
    docker start "student-${num}"
    docker exec -u root "student-${num}" bash -c "apt-get update -q && apt-get install -y vim nano -q" 2>/dev/null
    docker exec -u root "student-${num}" apt-get install -y vim nano -q 2>/dev/null
    echo "✓ Started student-${num}"
    ;;

  stop)
    docker stop "student-${num}"
    echo "✓ Stopped student-${num}"
    ;;

  reset)
    [ -z "$num" ] && echo "Usage: manage.sh reset <number|all>" && exit 1

    reset_one() {
      local n=$1
      local name="student-${n}"
      echo "=== Resetting ${name} ==="

      # Clear identity and SSH key as root
      docker exec -u root "$name" bash -c '
        git config --global --unset user.name  2>/dev/null || true
        git config --global --unset user.email 2>/dev/null || true
        git config --global --unset core.editor 2>/dev/null || true
        rm -f /home/gdk/.ssh/id_ed25519
        rm -f /home/gdk/.ssh/id_ed25519.pub
      '

      # Run git commands as gdk user (owns the repo)
      docker exec -u gdk "$name" bash -c '
        cd /gitlab-gdk/gitlab-development-kit/gitlab

        # Reset both fetch and push URLs back to official
        git remote set-url origin https://gitlab.com/gitlab-community/gitlab-org/gitlab.git 2>/dev/null || true
        git remote set-url --push origin git@gitlab.com:gitlab-community/gitlab-org/gitlab.git 2>/dev/null || true
        git remote remove upstream 2>/dev/null || true

        # Reset telemetry
        if [ -f /home/gdk/.local/bin/mise ]; then
          timeout 10 /home/gdk/.local/bin/mise x -- gdk config set telemetry.environment "" 2>/dev/null || true
        fi

        # Reset code
        git checkout master
        git reset --hard HEAD
        git clean -fd

        # Remove local branches
        git branch | grep -v "master" | xargs git branch -D 2>/dev/null || true

        # Prune stale remote tracking refs
        # git remote prune origin 2>/dev/null || true
      '

      echo "✓ ${name} reset complete"
    }

    if [ "$num" = "all" ]; then
      for i in $(seq -w 1 10); do
        reset_one "$i"
      done
    else
      reset_one "$num"
    fi
    ;;

  keys)
    if [ "$num" = "all" ]; then
      for i in $(seq -w 1 10); do
        echo "========== student-${i} (port $((2199 + 10#$i))) =========="
        cat /opt/gdk/student-keys/student-${i}
        echo ""
      done
    else
      [ -z "$num" ] && echo "Usage: manage.sh keys <number|all>" && exit 1
      echo "========== student-${num} (port $((2199 + 10#$num))) =========="
      cat /opt/gdk/student-keys/student-${num}
    fi
    ;;


  rekey)
    [ -z "$num" ] && echo "Usage: manage.sh rekey <number>" && exit 1
    name="student-${num}"
    ssh-keygen -t ed25519 -f "${KEY_DIR}/${name}" -N "" -C "${name}-gdk" -q -f "${KEY_DIR}/${name}"

    docker exec "$name" bash -c "
      echo $(cat ${KEY_DIR}/${name}.pub) > /home/gdk/.ssh/authorized_keys &&
      chmod 600 /home/gdk/.ssh/authorized_keys
    "
    echo "✓ ${name} rekeyed — old key no longer works"
    echo "  New key: ${KEY_DIR}/${name}"
    ;;

  list)
    docker ps -a --filter "name=student-" \
      --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
    ;;

  *)
    echo "Commands: add | remove | start | stop | list | setup-all | rekey"
    ;;

esac
