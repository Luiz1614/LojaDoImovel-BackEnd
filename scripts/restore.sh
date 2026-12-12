#!/usr/bin/env bash
#
# Restaura um dump gerado pelo scripts/backup.sh.
#
# Uso:
#   scripts/restore.sh ARQUIVO.dump                  restaura num banco de teste (lojadoimovel_restore_test)
#   scripts/restore.sh ARQUIVO.dump OUTRO_BANCO      restaura num banco com outro nome
#   scripts/restore.sh ARQUIVO.dump lojadoimovel_db  substitui o banco de PRODUÇÃO (pede confirmação)
#
# O dump sempre é restaurado primeiro num banco novo. Na produção, só depois que a
# restauração termina sem erro o script para a API, troca os bancos de nome e religa a
# API. O banco antigo não é apagado: fica guardado com o sufixo _antigo_DATA.
#
# Passo a passo completo em scripts/README.md.

set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEFAULT_TEST_DB="lojadoimovel_restore_test"

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

die() {
  log "ERRO: $*" >&2
  exit 1
}

usage() {
  sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 1
}

DUMP_FILE="${1:-}"
TARGET_DB="${2:-$DEFAULT_TEST_DB}"

[[ -n "$DUMP_FILE" ]] || usage
[[ -f "$DUMP_FILE" ]] || die "arquivo não encontrado: $DUMP_FILE"
[[ "$TARGET_DB" =~ ^[a-z_][a-z0-9_]*$ ]] || die "nome de banco inválido: '$TARGET_DB' (use só letras minúsculas, números e _)"

cd "$PROJECT_DIR"

db_env() {
  docker compose exec -T db printenv "$1" </dev/null | tr -d '\r'
}

# Roda um comando SQL no banco de manutenção "postgres".
psql_admin() {
  docker compose exec -T -e PGOPTIONS='--client-min-messages=warning' db \
    psql -v ON_ERROR_STOP=1 -q -U "$DB_USER" -d postgres -c "$1" </dev/null
}

# Cria o banco $1 do zero e restaura o dump nele, tudo numa transação só.
restore_into() {
  local db="$1"
  log "Criando o banco $db..."
  psql_admin "DROP DATABASE IF EXISTS \"$db\" WITH (FORCE);"
  psql_admin "CREATE DATABASE \"$db\" OWNER \"$DB_USER\";"
  log "Restaurando $(basename "$DUMP_FILE") em $db..."
  docker compose exec -T db pg_restore -U "$DB_USER" -d "$db" \
    --no-owner --exit-on-error --single-transaction <"$DUMP_FILE"
}

# Mostra quantas linhas cada tabela do banco $1 tem, para conferir a restauração.
show_counts() {
  docker compose exec -T db psql -U "$DB_USER" -d "$1" -c "
    SELECT table_name AS tabela,
           (xpath('/row/c/text()',
                  query_to_xml(format('SELECT count(*) AS c FROM %I.%I', table_schema, table_name),
                               false, true, '')))[1]::text::bigint AS linhas
      FROM information_schema.tables
     WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
     ORDER BY table_name;" </dev/null
}

DB_USER="$(db_env POSTGRES_USER)"
PROD_DB="$(db_env POSTGRES_DB)"
[[ -n "$DB_USER" && -n "$PROD_DB" ]] || die "não consegui ler POSTGRES_USER/POSTGRES_DB do container do banco. Ele está rodando?"

log "Conferindo a integridade do arquivo..."
docker compose exec -T db pg_restore -f /dev/null <"$DUMP_FILE" \
  || die "o arquivo não é um dump válido ou está corrompido: $DUMP_FILE"

# --- Restauração num banco separado (não mexe na produção) -------------------------
if [[ "$TARGET_DB" != "$PROD_DB" ]]; then
  restore_into "$TARGET_DB"
  show_counts "$TARGET_DB"
  log "Pronto. O backup foi restaurado no banco '$TARGET_DB'; a produção não foi alterada."
  log "Para apagar esse banco quando terminar de conferir:"
  log "  docker compose exec db psql -U $DB_USER -d postgres -c 'DROP DATABASE $TARGET_DB;'"
  exit 0
fi

# --- Restauração na produção ---------------------------------------------------------
cat <<EOF

ATENÇÃO: isto vai SUBSTITUIR o banco de produção '$PROD_DB' pelo conteúdo de:
  $DUMP_FILE

Tudo o que foi gravado depois desse backup deixa de aparecer no site.
A API fica parada por alguns segundos durante a troca.
O banco atual não é apagado: fica guardado com outro nome.

EOF
read -r -p "Para confirmar, digite o nome do banco ($PROD_DB): " answer
[[ "$answer" == "$PROD_DB" ]] || die "cancelado; nada foi alterado."

RESTORING_DB="${PROD_DB}_restaurando"
OLD_DB="${PROD_DB}_antigo_$(date '+%Y%m%d_%H%M%S')"

# Se a restauração falhar aqui, a produção continua intacta.
restore_into "$RESTORING_DB"
show_counts "$RESTORING_DB"

API_WAS_RUNNING="$(docker compose ps -q --status running api </dev/null)"
if [[ -n "$API_WAS_RUNNING" ]]; then
  log "Parando a API..."
  docker compose stop api </dev/null
  # Religa a API mesmo se a troca abaixo falhar.
  trap 'log "Religando a API..."; docker compose start api </dev/null' EXIT
fi

log "Trocando os bancos: '$PROD_DB' vira '$OLD_DB' e o restaurado vira '$PROD_DB'..."
psql_admin "SELECT pg_terminate_backend(pid, 10000) FROM pg_stat_activity
             WHERE datname IN ('$PROD_DB', '$RESTORING_DB') AND pid <> pg_backend_pid();" >/dev/null
psql_admin "ALTER DATABASE \"$PROD_DB\" RENAME TO \"$OLD_DB\";
            ALTER DATABASE \"$RESTORING_DB\" RENAME TO \"$PROD_DB\";"

log "Pronto. A produção agora usa o conteúdo do backup."
log "O banco anterior ficou guardado como '$OLD_DB'. Quando tiver certeza de que está tudo certo, apague com:"
log "  docker compose exec db psql -U $DB_USER -d postgres -c 'DROP DATABASE $OLD_DB;'"
