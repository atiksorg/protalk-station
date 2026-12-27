# ProTalk Station

Платформа для подключения ИИ-ботов **ProTalk** к умным колонкам через **Realtime Voice (`wss://live.pro-talk.ru/ws`)**.

## Структура проекта

- `/front` — тёмный многоязычный интерфейс (**RU / EN / KK**) на Svelte 5 + Vite: лендинг, личный кабинет с авторизацией «Войти через ProTalk» и гибридный мастер установки ботов.
- `/back` — сервер Node.js API: верификация входа ProTalk, прокси списка ботов (`account.pro-talk.ru/get_user_bots`), работа с БД `protalk_station` (`db.pro-talk.ru`), публикация конфигов в `file.pro-talk.ru/s3f`, выдача одноразовых токенов и `.protalk` конфигураций.
- `/devices/yandex` — прошивка, локальная веб-панель и настольный установщик **ProTalk Station** для Яндекс Станции с поддержкой `protalk-station://` и ProTalk Realtime Voice (`/ws`).

## Запуск

```bash
npm install
npm run build
PORT=3228 npm start
```

Сервер отдаёт собранный интерфейс (`/front/dist`) и API (`/back`) на одном порту `PORT` (по умолчанию `3228`). Также поддерживаются `npm run dev` для разработки и алиас `npm run duild`.

Для подключения базы данных `protalk_station` задайте `PROTALK_DB_USER_ID` в переменных окружения (см. `.env.example`).
