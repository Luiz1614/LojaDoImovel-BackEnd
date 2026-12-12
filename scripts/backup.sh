#!/usr/bin/env bash
#
# Backup do LojaDoImovel: banco PostgreSQL + imagens enviadas (uploads).
#
# 1. Gera um dump do banco (pg_dump, formato custom) em $BACKUP_DIR, confere se o
#    arquivo está íntegro e apaga os dumps locais com mais de $KEEP_DAYS dias.
# 2. Se RCLONE_REMOTE estiver configurado, envia o dump para o armazenamento externo,
#    copia as imagens novas e apaga lá os dumps com mais de $REMOTE_KEEP_DAYS dias.
# 3. Se HEALTHCHECK_URL estiver configurado, avisa o healthchecks.io no início,
#    no fim e em caso de falha.
#
# Configuração em /etc/lojadoimovel-backup.conf (modelo: scripts/backup.conf.example).
# Roda como root, agendado no cron. Passo a passo completo em scripts/README.md.

set -Eeuo pipefail
umask 077
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

CONFIG_FILE="${BACKUP_CONFIG:-/etc/lojadoimovel-backup.conf}"
if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG_FILE"
fi

BACKUP_DIR="${BACKUP_DIR:-/var/backups/lojadoimovel}"
KEEP_DAYS="${KEEP_DAYS:-7}"
RCLONE_REMOTE="${RCLONE_REMOTE:-}"
REMOTE_KEEP_DAYS="${REMOTE_KEEP_DAYS:-30}"
HEALTHCHECK_URL="${HEALTHCHECK_URL:-}"
LOCK_FILE="${LOCK_FILE:-/var/lock/lojadoimovel-backup.lock}"

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPLOADS_PATH_IN_CONTAINER="/app/wwwroot/uploads"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

ping_healthcheck() {
  [[ -n "$HEALTHCHECK_URL" ]] || return 0
  curl -fsS -m 10 --retry 3 -o /dev/null "${HEALTHCHECK_URL%/}${1:-}" \
    || log "AVISO: não foi possível avisar o healthchecks.io"
}

on_error() {
  local exit_code=$?
  log "ERRO: o backup falhou (linha $1, código $exit_code)."
  ping_healthcheck /fail
  exit "$exit_code"
}
trap 'on_error $LINENO' ERR

# Monta "remote:caminho" aceitando RCLONE_REMOTE com ou sem pasta ("nome:" ou "nome:pasta").
remote_path() {
  case "$RCLONE_REMOTE" in
    *:) printf '%s%s' "$RCLONE_REMOTE" "$1" ;;
    *)  printf '%s/%s' "${RCLONE_REMOTE%/}" "$1" ;;
  esac
}

# Descobre a pasta no servidor onde o Docker guarda o volume de imagens da API
# e grava em UPLOADS_DIR.
find_uploads_dir() {
  local container
  container="$(docker compose ps -q api </dev/null)"
  if [[ -z "$container" ]]; then
    log "ERRO: o container da API não está rodando; não dá para achar a pasta de imagens."
    return 1
  fi
  UPLOADS_DIR="$(docker inspect -f "{{range .Mounts}}{{if eq .Destination \"$UPLOADS_PATH_IN_CONTAINER\"}}{{.Source}}{{end}}{{end}}" "$container")"
  if [[ -z "$UPLOADS_DIR" || ! -d "$UPLOADS_DIR" ]]; then
    log "ERRO: pasta do volume de imagens não encontrada no servidor ('$UPLOADS_DIR')."
    return 1
  fi
}

# Evita dois backups ao mesmo tempo (por exemplo, o cron e uma execução manual).
if command -v flock >/dev/null 2>&1; then
  exec 9>"$LOCK_FILE"
  if ! flock -n 9; then
    log "Já existe um backup em andamento; saindo sem fazer nada."
    exit 0
  fi
fi

cd "$PROJECT_DIR"
ping_healthcheck /start
log "Iniciando backup (projeto: $PROJECT_DIR)"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

DUMP_FILE="$BACKUP_DIR/lojadoimovel_db_$(date '+%Y-%m-%d_%H%M%S').dump"
TMP_FILE="$DUMP_FILE.partial"
trap 'rm -f "$TMP_FILE"' EXIT

# --- 1. Dump do banco -------------------------------------------------------------
log "Gerando o dump do banco..."
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' </dev/null >"$TMP_FILE"

# Lê o arquivo inteiro com o pg_restore (sem gravar em banco nenhum): se o dump estiver
# truncado ou corrompido, o backup falha aqui em vez de guardar um arquivo inútil.
log "Conferindo a integridade do dump..."
docker compose exec -T db pg_restore -f /dev/null <"$TMP_FILE"

mv "$TMP_FILE" "$DUMP_FILE"
log "Dump salvo: $DUMP_FILE ($(du -h "$DUMP_FILE" | cut -f1))"

log "Apagando dumps locais com mais de $KEEP_DAYS dias..."
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'lojadoimovel_db_*.dump' -mtime +"$KEEP_DAYS" -print -delete

# --- 2. Cópia fora da VPS -----------------------------------------------------------
if [[ -n "$RCLONE_REMOTE" ]]; then
  log "Enviando o dump para $(remote_path db)..."
  rclone copy "$DUMP_FILE" "$(remote_path db)"

  # "copy" (e não "sync") nunca apaga nada no destino: se uma imagem sumir do servidor,
  # por engano ou por ataque, a cópia externa continua lá.
  find_uploads_dir
  log "Copiando as imagens novas de $UPLOADS_DIR para $(remote_path uploads)..."
  rclone copy "$UPLOADS_DIR" "$(remote_path uploads)"

  log "Apagando do armazenamento externo os dumps com mais de $REMOTE_KEEP_DAYS dias..."
  rclone delete --min-age "${REMOTE_KEEP_DAYS}d" "$(remote_path db)"
else
  log "AVISO: RCLONE_REMOTE não está configurado; o backup ficou só nesta VPS."
fi

log "Backup concluído."
ping_healthcheck
