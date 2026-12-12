# Backup do banco e das imagens

O `backup.sh` roda todo dia na VPS, agendado no cron, e guarda:

| O quê | Onde | Por quanto tempo |
|---|---|---|
| Dump do banco (`pg_dump`, formato custom) | VPS, em `/var/backups/lojadoimovel` | 7 dias |
| Dump do banco, criptografado | Backblaze B2 (via rclone) | 30 dias |
| Imagens enviadas (volume `uploads_data`), criptografadas | Backblaze B2 (via rclone) | Sempre; nada é apagado lá |

Cada dump é conferido com o `pg_restore` antes de ser guardado. Se o arquivo vier corrompido, o backup falha em vez de guardar um arquivo inútil.

O `restore.sh` restaura um desses dumps, num banco de teste ou na produção.

---

## Configuração na VPS (uma vez só)

Todos os comandos abaixo são executados como **root**. Os scripts chegam em `/home/deploy/apps/api/scripts` pelo deploy normal (`git pull`).

### 1. Criar o armazenamento no Backblaze B2

1. Crie uma conta em [backblaze.com](https://www.backblaze.com/) (B2 Cloud Storage). Os primeiros 10 GB são grátis.
2. Em **Buckets → Create a Bucket**:
   - nome: precisa ser único no mundo, ex. `lojadoimovel-backup-xyz`;
   - **Files in Bucket: Private**;
   - em **Lifecycle Settings**, escolha **Keep only the last version of the file**. Sem isso, os arquivos apagados continuam ocupando espaço.
3. Em **Application Keys → Add a New Application Key**: dê acesso só a esse bucket, com **Read and Write**. Anote o `keyID` e o `applicationKey`: a chave só aparece uma vez.

### 2. Instalar e configurar o rclone

```bash
apt update && apt install -y rclone
rclone config
```

Crie dois remotes:

1. **`b2`**, a conexão com o Backblaze: `n` (new remote) → name `b2` → storage `b2` → `account` = keyID → `key` = applicationKey → Enter nas demais perguntas.
2. **`lojadoimovel-backup`**, que criptografa tudo antes de enviar: `n` → name `lojadoimovel-backup` → storage `crypt` → remote `b2:NOME_DO_BUCKET` → filename_encryption `standard` → directory_name_encryption `true` → na senha, `g` para gerar → na segunda senha (salt), `g` de novo.

> **Guarde as duas senhas do crypt fora da VPS** (num gerenciador de senhas, por exemplo). Sem elas ninguém consegue ler os backups, nem você. Se a VPS for perdida, a configuração do rclone vai junto.

Confira se o remote funciona:

```bash
rclone lsd b2:NOME_DO_BUCKET
rclone ls lojadoimovel-backup:
```

### 3. Criar o arquivo de configuração

```bash
cp /home/deploy/apps/api/scripts/backup.conf.example /etc/lojadoimovel-backup.conf
chmod 600 /etc/lojadoimovel-backup.conf
nano /etc/lojadoimovel-backup.conf
```

Os valores padrão já servem. O `RCLONE_REMOTE` precisa ser o nome do remote crypt (`lojadoimovel-backup:`).

### 4. Rodar o primeiro backup na mão

```bash
bash /home/deploy/apps/api/scripts/backup.sh
ls -lh /var/backups/lojadoimovel
rclone ls lojadoimovel-backup:
```

### 5. Testar a restauração

Restaure o dump num banco de teste. A produção não é alterada:

```bash
cd /home/deploy/apps/api
bash scripts/restore.sh /var/backups/lojadoimovel/lojadoimovel_db_AAAA-MM-DD_HHMMSS.dump
```

O script mostra quantas linhas cada tabela tem. Você também pode abrir o banco `lojadoimovel_restore_test` no DBeaver. Depois, apague o banco de teste com o comando que o script mostra no final.

### 6. Agendar no cron

```bash
crontab -e
```

Adicione esta linha (todo dia às 06:00 UTC, que são 03:00 em Brasília):

```
0 6 * * * /bin/bash /home/deploy/apps/api/scripts/backup.sh >> /var/log/lojadoimovel-backup.log 2>&1
```

Confira com `crontab -l`. Para ver como foram as últimas execuções:

```bash
tail -n 50 /var/log/lojadoimovel-backup.log
```

### 7. (Opcional) Receber aviso se o backup falhar

1. Crie uma conta em [healthchecks.io](https://healthchecks.io/) (o plano grátis é suficiente).
2. **Add Check** → Period: **1 day**, Grace: **2 hours** → copie a **Ping URL**.
3. Coloque a URL em `HEALTHCHECK_URL` no `/etc/lojadoimovel-backup.conf` e rode o backup uma vez na mão.

A partir daí, se o backup falhar ou não rodar por um dia, você recebe um e-mail.

---

## Restaurar

Todos os comandos abaixo são executados como root, dentro de `/home/deploy/apps/api`.

### Conferir um backup sem mexer na produção

```bash
bash scripts/restore.sh /var/backups/lojadoimovel/ARQUIVO.dump
```

### Voltar a produção para um backup

```bash
bash scripts/restore.sh /var/backups/lojadoimovel/ARQUIVO.dump lojadoimovel_db
```

O script pede para você digitar o nome do banco para confirmar e então:

1. restaura o dump num banco separado (se algo der errado aqui, a produção continua intacta);
2. para a API, troca os bancos de nome e religa a API;
3. guarda o banco anterior como `lojadoimovel_db_antigo_DATA`, sem apagá-lo.

Quando tiver certeza de que está tudo certo, apague o banco antigo com o comando que o script mostra no final.

### Baixar um backup do armazenamento externo

```bash
rclone ls lojadoimovel-backup:db
rclone copy lojadoimovel-backup:db/ARQUIVO.dump /var/backups/lojadoimovel/
```

### Restaurar as imagens

```bash
UPLOADS_DIR=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/app/wwwroot/uploads"}}{{.Source}}{{end}}{{end}}' "$(docker compose ps -q api)")
rclone copy lojadoimovel-backup:uploads "$UPLOADS_DIR"
docker compose exec -u root api sh -c 'chown -R "$APP_UID" /app/wwwroot/uploads'
```

O último comando devolve os arquivos ao usuário da API, para ela continuar conseguindo gravar imagens novas.

### Se a VPS for perdida

1. Na VPS nova, instale o Docker, clone o repositório em `/home/deploy/apps/api` e recrie o `.env`.
2. Instale o rclone e recrie os remotes `b2` e `lojadoimovel-backup` com a **mesma** chave do B2 e as **mesmas** senhas do crypt.
3. Suba só o banco: `docker compose up -d db`.
4. Baixe o dump mais recente (veja acima) e restaure: `bash scripts/restore.sh ARQUIVO.dump lojadoimovel_db`.
5. Suba a API: `docker compose up -d`.
6. Restaure as imagens (veja acima).
7. Refaça os passos 3 e 6 da configuração (arquivo de configuração e cron).
