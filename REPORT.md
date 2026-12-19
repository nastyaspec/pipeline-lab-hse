# Домашнее задание № 3. Сквозной пайплайн

НИУ ВШЭ, ФКН, магистратура "Инженерия данных"  
Попкова Анастасия, МИНДА-261  
Семинар наставника

## Занятие 1

### Подготовка стенда

Локальная среда - macOS 26.4 (Apple Silicon). Использованы Python 3.12.16, Docker Engine 29.10.2, Docker Compose 5.8.1 и JFrog CLI 2.138.1.

В конфигурации JFrog Container Registry и PostgreSQL предусмотрены отдельные тома. Пароль PostgreSQL передается через переменную окружения. При первом запуске из корня проекта локальные файлы создаются один раз.

```bash
mkdir -p jcr-keys
(
  umask 077
  test -e jcr-keys/master.key || openssl rand -hex 32 > jcr-keys/master.key
  test -e .env || printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 24)" > .env
)
docker compose config -q
docker compose up -d
docker compose ps
curl -fsS localhost:8081/artifactory/api/system/ping
```

Контейнеры `artifactory` и `artifactory-postgres` перешли в состояние `healthy`. API вернул `OK`.

### Локальная проверка приложения

```bash
cd app
python3.12 -m venv venv
. venv/bin/activate
python -m pip install -r requirements-dev.txt
python -m pip check
ruff check .
pytest tests -v
```

Конфликтов зависимостей и замечаний Ruff нет. Все три теста прошли. Проверены код ответа главной страницы, имя сервиса, наличие версии и ответ маршрута /health.

После запуска приложения командой `python -m flask --app app run --port 8000` оба запроса вернули HTTP 200.

```console
$ curl localhost:8000/
{"service":"demo-app","version":"dev"}
$ curl localhost:8000/health
{"status":"ok"}
```
