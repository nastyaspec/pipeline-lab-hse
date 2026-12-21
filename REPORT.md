# Домашнее задание № 3. Сквозной пайплайн

НИУ ВШЭ, ФКН, магистратура "Инженерия данных"  
Попкова Анастасия, МИНДА-261  
Семинар наставника

## Занятие 1

### Первый push

В ветку `main` репозитория [pipeline-lab-hse](https://github.com/nastyaspec/pipeline-lab-hse) отправлен первый коммит `b2dbe50`.

![Репозиторий после первого push](screenshots/lesson1-step00.png)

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

### Проверки и сборка в GitHub Actions

При push в main запускается [ci.yml](.github/workflows/ci.yml). В [первом прогоне](https://github.com/nastyaspec/pipeline-lab-hse/actions/runs/50500849552) Ruff завершился без ошибок, pytest вернул `3 passed in 0.14s`. После успешной проверки запускается задание docker. Хеш коммита передается в APP_VERSION и используется как тег образа.

[Запуск CI](screenshots/lesson1-ci-start.png) · [Результаты pytest](screenshots/lesson1-pytest.png) · [Сборка Docker](screenshots/lesson1-docker.png)

### Проверка образа с Trivy

Для `python:3.8-slim` на Debian 12.7 Trivy обнаружил 9 находок уровня CRITICAL. Параметр `exit-code: "1"` остановил [прогон](https://github.com/nastyaspec/pipeline-lab-hse/actions/runs/50503663385) на этапе сканирования. После замены базового образа на `python:3.12-slim` на Debian 13.8 [повторная проверка](https://github.com/nastyaspec/pipeline-lab-hse/actions/runs/50505032106) прошла без критических находок. Фильтр по уровню опасности остался прежним.

[Остановка сборки](screenshots/lesson1-trivy-error.png) · [Находки Trivy](screenshots/lesson1-trivy-findings.png) · [Проверка после обновления](screenshots/lesson1-trivy-pass.png)

### Публикация и загрузка через Artifactory

После сканирования GitHub Actions опубликовал [образ в GHCR](https://github.com/nastyaspec/pipeline-lab-hse/pkgs/container/pipeline-lab-hse) с тегами `latest` и `827cb19392824c01e0dc247b27a4b63b51e729ee`. В JCR создан удаленный репозиторий `docker-ghcr` для `https://ghcr.io` и включен в виртуальный репозиторий `docker`.

```bash
docker login localhost:8081 -u admin
docker pull --platform linux/amd64 localhost:8081/docker/nastyaspec/pipeline-lab-hse:latest
```

Digest загруженного образа совпал с GHCR (`sha256:5a3ef9f6fe7c09be543c25011fb2004713c1d3581e9308bd977639e1c85025ac`).

[Пакет в GHCR](screenshots/lesson1-ghcr.png) · [Теги образа](screenshots/lesson1-ghcr-tags.png)

### Деплой

Для запуска на Apple Silicon в [Compose](docker-compose.deploy.yml) указана платформа опубликованного образа `linux/amd64`. Приложение запущено из корня проекта отдельно от стенда JCR.

```console
$ docker compose -p pipeline-deploy -f docker-compose.deploy.yml up -d
$ curl localhost:8080/health
{"status":"ok"}
$ curl localhost:8080
{"service":"demo-app","version":"827cb19392824c01e0dc247b27a4b63b51e729ee"}
$ docker compose -p pipeline-deploy -f docker-compose.deploy.yml ps --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
NAME       IMAGE                                                      STATUS          PORTS
demo-app   localhost:8081/docker/nastyaspec/pipeline-lab-hse:latest   Up 47 seconds   127.0.0.1:8080->8000/tcp
```

Версия приложения совпала с полным хешем коммита, полученным командой `git rev-parse HEAD` на момент деплоя.

## Занятие 2

### Задание 1. Кеширование зависимостей и слоев Docker

В [ci.yml](.github/workflows/ci.yml) ключ кеша pip зависит от файла зависимостей. BuildKit сохраняет слои в кеше GitHub Actions и получает их при следующей сборке.

```yaml
# lint-test
- uses: actions/setup-python@v5
  with:
    python-version: "3.12"
    cache: pip
    cache-dependency-path: app/requirements-dev.txt

# docker (фрагмент)
- uses: docker/setup-buildx-action@v3
- name: Build image
  uses: docker/build-push-action@v6
  with:
    context: app
    load: true
    cache-from: type=gha
    cache-to: type=gha,mode=max
```

| Запуск | Коммит | Задача docker | Шаг Build image |
| --- | --- | ---: | ---: |
| [Первый](screenshots/task01-cache-before.png) | `ec3b360` | 59 с | 19 с |
| [Повторный](screenshots/task01-cache-after.png) | `dacfaef` | 35 с | 5 с |

Во втором коммите изменился только README.md, поэтому BuildKit повторно использовал слои приложения, включая установку зависимостей (`RUN pip install` отмечен как `CACHED`).

Время задачи docker сократилось на 24 с (41%), а самой сборки на 14 с (74%).

Для публикации выбрала отдельный шаг docker/build-push-action с `push: true`. Он запускается после проверки Trivy, поэтому при обнаружении критической уязвимости публикация пропускается.

### Задание 2. Версия из Git-тега

В [ci.yml](.github/workflows/ci.yml) добавила запуск по тегам `v*`. Для ветки main приложение получает полный SHA коммита, для релиза `v0.1.0` получает версию `0.1.0` из metadata-action. Автоматическое создание latest отключено, этот тег обновляет только main.

```yaml
      - name: Generate image tags
        id: meta
        uses: docker/metadata-action@v5
        with:
          images: ghcr.io/nastyaspec/pipeline-lab-hse
          flavor: latest=false
          tags: |
            type=sha
            type=semver,pattern={{version}}
            type=raw,value=latest,enable=${{ github.ref == 'refs/heads/main' }}
```

В этом задании после проверки Trivy публикую уже собранный образ командой `docker push` для каждого тега из списка metadata-action. Повторная сборка для публикации не требуется.

В GHCR у релизного образа видны теги `0.1.0` и `sha-b0c0de5`. Тег `latest` остался у предыдущей сборки из main.

![Теги релиза 0.1.0 в GHCR](screenshots/task02-ghcr-tags.png)

Через виртуальный репозиторий Artifactory загрузила образ `localhost:8081/docker/nastyaspec/pipeline-lab-hse:0.1.0` и запустила его с `IMAGE_TAG=0.1.0`. Версия в ответе приложения совпала с номером релиза.

```console
$ curl localhost:8080/health
{"status":"ok"}
$ curl localhost:8080
{"service":"demo-app","version":"0.1.0"}
```

![Загрузка релиза через Artifactory, запуск и проверка demo-app](screenshots/task02-deploy.png)

### Задание 3. Проверка уязвимостей HIGH и CRITICAL

После добавления уровня HIGH в [прогоне №11](https://github.com/nastyaspec/pipeline-lab-hse/actions/runs/50766697250/job/156659235808) тесты и сборка образа прошли успешно. Задание docker [остановилось на шаге Scan image with Trivy](screenshots/task03-trivy-run11.png).

У большинства показанных находок HIGH статус `affected`, а для `perl-base` (CVE-2026-9538) исправление отложено (`fix_deferred`). В колонке `Fixed Version` для этих пакетов нет исправленной версии для используемого выпуска Debian. Поэтому обычное обновление пакетов не гарантирует устранения всех находок.

[Начало таблицы Trivy](screenshots/task03-high-1.png) · [Продолжение](screenshots/task03-high-2.png) · [Статус fix_deferred и код выхода 1](screenshots/task03-high-3.png)

Для повторного запуска добавила `ignore-unfixed: true`. Этот фильтр исключает из результатов находки без доступного исправления. Сами уязвимости остаются в образе.

В [повторном прогоне](https://github.com/nastyaspec/pipeline-lab-hse/actions/runs/50768936324/job/156666677733) Trivy показал 0 находок HIGH и CRITICAL с доступным исправлением для Debian 13.8 и всех проверенных пакетов Python. Задание docker завершилось успешно за 40 с. После фильтрации не осталось CVE, для которых можно указать исправленную версию. Поэтому я не добавляла исключения в .trivyignore и не меняла Dockerfile. При следующих сборках Trivy снова проверит наличие исправлений.

![Сводка Trivy после фильтрации](screenshots/task03-filtered.png)

### Задание 4. Исправление пайплайна

1. Лишний отступ перед `ruff check app` нарушал структуру YAML. Выровняла шаг по уровню `pip install` и `pytest`.
2. Docker [отклонил имя образа](screenshots/task04-image-name.png) с ошибкой `repository name must be lowercase`. Заменила `DEMO-APP` на `demo-app` в переменной `IMAGE`.
3. GHCR [отклонил анонимную публикацию](screenshots/task04-ghcr-403.png) с кодом `403 Forbidden`. Перед `Push image` добавила вход в `ghcr.io` через `docker/login-action@v3` с `GITHUB_TOKEN`.

После трех исправлений запуск №4 для коммита `1ed8f2e` прошел за 1 мин 3 с. В следующем коммите удалила временный workflow.

![История запусков broken.yml](screenshots/task04-success.png)

### Задание 5. Smoke-тест

В тестовом контейнере временно заменила обработчик /health, чтобы вернуть HTTP 500. В [первом запуске](screenshots/task05-reset.png) соединение сбросилось до получения HTTP-ответа (curl 56). Добавила до десяти попыток подключения с паузой в секунду. Как только сервер отвечает, тест проверяет код HTTP, поле status и версию приложения.

В [прогоне №18](screenshots/task05-http500.png) после повторного подключения сервер вернул HTTP 500 и `{"status":"error"}`. Задача smoke завершилась с кодом 1. После восстановления штатной команды запуска [прогон №19](screenshots/task05-success.png) прошел за 13 с на этапе smoke. Запрос /health вернул HTTP 200 и `{"status":"ok"}`, а версия приложения совпала с SHA коммита `11c673d`.

Фрагмент [ci.yml](.github/workflows/ci.yml)

```yaml
  smoke:
    needs: docker
    runs-on: ubuntu-latest
    permissions:
      packages: read
      contents: read
    env:
      EXPECTED: ${{ needs.docker.outputs.version }}
    steps:
      - uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      - name: Pull and start published image
        run: |
          image="ghcr.io/nastyaspec/pipeline-lab-hse:sha-${GITHUB_SHA:0:7}"
          docker pull "$image"
          docker run -d --name smoke -p 127.0.0.1:8000:8000 "$image"

      - name: Check health and version
        run: |
          set -eo pipefail
          for attempt in {1..10}; do
            if code=$(curl -sS --max-time 3 -o health.json -w '%{http_code}' http://127.0.0.1:8000/health); then
              echo "GET /health HTTP $code"
              cat health.json
              test "$code" = 200
              jq -e '.status == "ok"' health.json
              break
            fi
            if [ "$attempt" = 10 ]; then exit 1; fi
            sleep 1
          done
          curl -fsS --max-time 3 http://127.0.0.1:8000/ | tee index.json
          jq -e --arg expected "$EXPECTED" '.version == $expected' index.json

      - name: Show container logs
        if: failure()
        run: docker logs smoke

      - name: Remove test container
        if: always()
        run: docker rm -f smoke
```

### Задание 6. Перенос образа из staging в release

В [скрипте](scripts/release.sh) команда `jf rt docker-promote` принимает имя образа, исходный и целевой репозитории. Параметр `--source-tag` ограничивает операцию одной версией, а `--copy=true` сохраняет копию в staging.

При прямом push в release можно случайно загрузить другой локальный образ. При promotion Artifactory копирует уже проверенную версию внутри реестра без повторной сборки. Скрипт дополнительно сравнивает идентификаторы образов в staging и release. [Compose](docker-compose.deploy.yml) запускает приложение только из docker-release-local.

Оба локальных Docker-репозитория создала через интерфейс JFrog. После проверки версии 0.1.0 в staging выполнила перенос и проверила результат.

```console
$ bash scripts/release.sh promote 0.1.0
Promoted image pipeline-lab to: docker-release-local repository.
Found 10 artifacts.
```

Digest образа в staging и release совпал. Контейнер запустился из `localhost:8081/docker-release-local/pipeline-lab:0.1.0`. После первой неудачной попытки подключения повторный запрос к /health вернул `{"status":"ok"}`, а ответ / подтвердил версию 0.1.0. Весь скрипт от загрузки до проверки занял 24 с.

![Перенос, список файлов release и проверка контейнера](screenshots/task06-promotion.png)

### Задание 7. Откат на предыдущую версию

Перед обновлением запрос к `http://localhost:8080/` вернул `{"service":"demo-app","version":"0.1.0"}`. При первом запуске `bash scripts/rollback-demo.sh 1.0.0 0.1.0` Artifactory вернул `not found` для тега 1.0.0. Скрипт остановился до смены контейнера.

![Первая попытка загрузки](screenshots/task07-pull-first.png)

Команда отката `bash scripts/release.sh rollback 0.1.0` переключает Compose на готовый образ из release. Без реестра и локальной копии пришлось бы искать старый коммит и заново собирать образ. Это увеличило бы простой, а версии зависимостей могли бы измениться. Тег `latest` может уже указывать на новую сборку. Для отката подходят теги версии или коммита при условии, что их не перезаписывают. Digest однозначно фиксирует содержимое образа.

Повторный запуск завершился успешно. Загрузка, проверка в staging, перенос в release и запуск заняли 26 с без учета CI. Откат с проверками занял 5 с, то есть на 21 с меньше. После отката из ответа исчезло добавленное в версии 1.0.0 поле `api_version`.

```console
$ bash scripts/rollback-demo.sh 1.0.0 0.1.0
Deploy including staging and promotion: 26 s
Before rollback: {"api_version":"v1","service":"demo-app","version":"1.0.0"}
After rollback:  {"service":"demo-app","version":"0.1.0"}
Rollback including checks: 5 s
```

![Перенос, ответы curl до и после отката и повторный деплой](screenshots/task07-rollback.png)

### Задание 8. Полный цикл

Для коммита `c30c112` успешно прошли оба запуска CI. Сборка main заняла 1 мин 14 с, сборка v1.0.0 заняла 1 мин 27 с.

![Запуски main и v1.0.0](screenshots/task08-ci.png)
![Теги 1.0.0 и sha-c30c112 в GHCR](screenshots/task08-ghcr.png)

При загрузке из GHCR по тегу `1.0.0` и через Artifactory по тегу `sha-c30c112` Docker показал одинаковый digest `sha256:9c8d7b27dc2eb46f232239d35c26c191d837a690ef0efdae6472cae1ad112a73`. Скрипт повторяет запрос по версии. Если он снова завершается ошибкой, скрипт получает образ через Artifactory по тегу коммита и сверяет ID с релизом из GHCR до отправки в staging.

В `.github/workflows` остался только `ci.yml`. В `.trivyignore` нет исключений. В комментарии указаны результат сканирования и порядок проверки новых уязвимостей.

После проверки в staging команда `jf rt docker-promote` скопировала образ 1.0.0 в `docker-release-local`. Digest в обоих репозиториях совпал. После демонстрации отката команда `bash scripts/release.sh deploy 1.0.0` за 5 с снова запустила контейнер из release. Compose показал статус Up, запрос к `/health` вернул `{"status":"ok"}`, а запрос к `/` подтвердил версию 1.0.0.

[Вывод promotion и Docker Compose](screenshots/task07-rollback.png)

#### Обновление до 1.0.1 и откат

Для тега `v1.0.1` использовала готовый образ из Artifactory. После проверки в staging скрипт перенес его в release без пересборки. В обоих репозиториях digest совпал. После каждого запуска первый запрос получил пустой ответ, затем `/health` вернул `{"status":"ok"}`.

```console
$ bash scripts/rollback-demo.sh 1.0.1 1.0.0
Deploy including staging and promotion: 27 s
Before rollback: {"api_version":"v1","service":"demo-app","version":"1.0.1"}
After rollback:  {"api_version":"v1","service":"demo-app","version":"1.0.0"}
Rollback including checks: 6 s
```

Сам откат занял 5 с, с дополнительной проверкой версии получилось 6 с при лимите в одну минуту. После отката Compose показал статус Up для контейнера `demo-app` из `docker-release-local/pipeline-lab:1.0.0`.

![Деплой 1.0.1 и возврат к 1.0.0](screenshots/task08-rollback.png)

#### Итоговая проверка

| Пункт | Результат | Подтверждение |
| --- | --- | --- |
| Workflow | В каталоге остался только `ci.yml` | [Список файлов](screenshots/task08-checklist.png) |
| Trivy | В `.trivyignore` указана причина отсутствия исключений | [Комментарии](screenshots/task08-checklist.png) |
| CI | Оба запуска для main и v1.0.0 прошли успешно | [GitHub Actions](screenshots/task08-ci.png) |
| Деплой | Compose получает образ из `docker-release-local` | [Конфигурация](screenshots/task08-checklist.png) |
| Откат | Возврат к 1.0.0 с проверками занял 6 с | [Замер времени](screenshots/task08-rollback.png) |

Скрипт передает версию через `IMAGE_TAG`. Значение 0.1.0 в файле Compose используется по умолчанию. После отката запрос к `/health` вернул `{"status":"ok"}`, а запрос к `/` подтвердил версию 1.0.0.

![Список workflow, настройки Trivy и Compose, ответы сервиса после отката](screenshots/task08-checklist.png)
