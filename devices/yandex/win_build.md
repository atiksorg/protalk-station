# Сборка ProTalk Station для Windows (`/devices/yandex`)

Инструкция описывает два вида сборки под Windows 10/11 (x64):

1. **Настольный установщик `.exe`** (`ProTalkStationSetup-windows-amd64.exe`) — приложение для компьютера, которое находит Яндекс Колонку в локальной сети, принимает `protalk-station://` или файл `.protalk` и устанавливает прошивку.
2. **Прошивка для самой Яндекс Колонки** (`station-arm64.zip`, `station-armv7.zip`) — кросс-компиляция под ARM-процессоры колонки прямо из Windows через `build.ps1`.

---

## Быстрая автоматическая сборка `.exe` (рекомендуется)

В папке `devices\yandex` лежат готовые скрипты **`build-exe.bat`** и **`build-exe.ps1`**. Они сами проверяют и при необходимости устанавливают все зависимости (**Node.js 22+**, **Visual Studio Build Tools C++**, **Rust 1.85+ MSVC**), собирают веб-интерфейс установщика, компилируют `.exe` и (по желанию) регистрируют схему `protalk-station://` и файлы `.protalk` в Windows.

- **Самый простой способ:** дважды кликните по **`devices\yandex\build-exe.bat`** (скрипт задаст 4 коротких вопроса со значениями по умолчанию — достаточно нажимать `Enter`).
- **Запуск из PowerShell:**
  ```powershell
  cd devices\yandex
  powershell -ExecutionPolicy Bypass -File .\build-exe.ps1
  ```
- **Полностью тихая сборка без вопросов:**
  ```powershell
  .\build-exe.bat -NonInteractive -Version dev -Repo atiksorg/protalk-station
  ```

Готовый файл появится в `devices\yandex\build\setup\ProTalkStationSetup-windows-amd64.exe` (рядом сохранится `.sha256`).

---

## 1. Базовые требования (для ручной сборки установщика `.exe`)

Установите на Windows:

- **Node.js 22+** (или 24+) — [nodejs.org](https://nodejs.org/)
- **Rust (stable, toolchain `x86_64-pc-windows-msvc`)** — [rustup.rs](https://rustup.rs/)
- **Visual Studio Build Tools** с компонентом **«Разработка классических приложений на C++»** (Desktop development with C++, включая Windows SDK и линковщик MSVC)

Проверка в PowerShell:

```powershell
node -v
npm -v
rustc -V
cargo -V
```

---

## 2. Сборка настольного установщика `.exe` (Windows)

Все команды выполняются в **PowerShell** из папки `devices\yandex`:

```powershell
cd devices\yandex
```

### Шаг 1. Соберите веб-интерфейс установщика

Установщик встраивает собранный Svelte-интерфейс из `build/ui/installer` прямо внутрь `.exe` на этапе компиляции Rust (`jarvis/setup/build.rs`).

```powershell
npm install
npm run build:installer
```

Проверьте, что появилась папка `devices\yandex\build\ui\installer` с `index.html` и ассетами.

### Шаг 2. Соберите `.exe` в Release-режиме

```powershell
$env:JARVIS_VERSION = "dev"
$env:JARVIS_REPO = "atiksorg/protalk-station"

cd jarvis
cargo build --release -p jarvis-setup
```

> Примечание: если `Cargo.lock` не менялся после обновления зависимостей, можно добавить флаг `--locked`. Если менялся — запускайте без `--locked`.

### Шаг 3. Заберите готовый бинарник

Готовый файл находится здесь:

```text
devices\yandex\jarvis\target\release\jarvis-setup.exe
```

Для распространения скопируйте и переименуйте его:

```powershell
New-Item -ItemType Directory -Force -Path ..\build\setup | Out-Null
Copy-Item .\target\release\jarvis-setup.exe ..\build\setup\ProTalkStationSetup-windows-amd64.exe -Force
```

### Шаг 4. Проверка запуска и аргументов ProTalk Station

```powershell
# Обычный запуск мастера установки
.\build\setup\ProTalkStationSetup-windows-amd64.exe

# Запуск с файлом конфигурации из личного кабинета
.\build\setup\ProTalkStationSetup-windows-amd64.exe --config C:\path\to\protalk-bot.protalk

# Запуск с deep-link ссылкой (как из кнопки «Открыть в ProTalk Station»)
.\build\setup\ProTalkStationSetup-windows-amd64.exe --uri "protalk-station://install?token=YOUR_TOKEN&api=https://your-domain"
```

---

## 3. Регистрация протокола `protalk-station://` в Windows

Чтобы кнопка **«Открыть в ProTalk Station»** в браузере автоматически открывала собранный `.exe` и передавала ему одноразовый токен установки, зарегистрируйте URI-схему в реестре текущего пользователя (права администратора не требуются):

```powershell
$exe = (Resolve-Path .\build\setup\ProTalkStationSetup-windows-amd64.exe).Path

New-Item -Path "HKCU:\Software\Classes\protalk-station" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\Classes\protalk-station" -Name "(Default)" -Value "URL:ProTalk Station Protocol"
Set-ItemProperty -Path "HKCU:\Software\Classes\protalk-station" -Name "URL Protocol" -Value ""

New-Item -Path "HKCU:\Software\Classes\protalk-station\shell\open\command" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\Classes\protalk-station\shell\open\command" -Name "(Default)" -Value "`"$exe`" `"%1`""
```

Опционально — привязка двойного клика по файлам `.protalk`:

```powershell
New-Item -Path "HKCU:\Software\Classes\.protalk" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\Classes\.protalk" -Name "(Default)" -Value "ProTalkStation.Config"

New-Item -Path "HKCU:\Software\Classes\ProTalkStation.Config\shell\open\command" -Force | Out-Null
Set-ItemProperty -Path "HKCU:\Software\Classes\ProTalkStation.Config\shell\open\command" -Name "(Default)" -Value "`"$exe`" --config `"%1`""
```

---

## 4. Сборка прошивки Яндекс Колонки из Windows (`build-firmware.bat` / `build.ps1`)

Этот шаг нужен только если вы меняли Rust-код самой прошивки (`devices/yandex/jarvis/core`) или локальной веб-панели колонки (`devices/yandex/jarvisd/ui`).

### Быстрая автоматическая сборка прошивки (рекомендуется)

В папке `devices\yandex` лежат готовые скрипты **`build-firmware.bat`** и **`build-firmware.ps1`**:

- **Самый простой способ:** дважды кликните по **`devices\yandex\build-firmware.bat`**.
  Скрипт спросит модель колонки / архитектуру (`armv7` — Станция Миди, `arm64` — Лайт/Мини/Станция 2/3/Стрит, либо обе сразу), сам проверит и установит недостающие инструменты (**Node.js 22+**, **Rust + ARM-таргеты**, **Zig**, **CMake**, **Ninja**, **Python 3**, **LLVM**), соберёт панель и упакует `station-armv7.zip` / `station-arm64.zip`.
- **Тихая сборка из PowerShell только под `armv7`:**
  ```powershell
  cd devices\yandex
  .\build-firmware.bat -NonInteractive -Arch armv7
  ```

Готовый файл `station-<arch>.zip` появится в `devices\yandex\build\release\`. Его можно выбрать прямо в окне установщика `ProTalkStationSetup-windows-amd64.exe` на шаге **«Настройки» → «Файл прошивки»** (или скопировать вместе с `SHA256SUMS` рядом с `.exe`).

### Ручная сборка через `build.ps1`

Если хотите поставить инструменты вручную, добавьте в `PATH`:

- **Zig 0.15.x** (`zig`) — кросс-компилятор C/линковщик для musl/glibc
- **CMake** (`cmake`) и **Ninja** (`ninja`)
- **Python 3** (`python`)
- **LLVM** (нужен `libclang.dll` в `C:\Program Files\LLVM\bin` при сборке под `armv7`)

Установите Rust-таргеты для колонок:

```powershell
rustup update stable
rustup target add aarch64-unknown-linux-musl armv7-unknown-linux-musleabihf armv7-unknown-linux-gnueabihf
```

Запуск из папки `devices\yandex`:

```powershell
npm install
npm run build:panel

$env:VERSION = "dev"
$env:REPO = "atiksorg/protalk-station"
.\build.ps1
```

Чтобы собрать прошивку только под одну архитектуру (например, только 64-битные колонки `arm64` или только `armv7`):

```powershell
$env:STATION_ARCHES = "armv7"
.\build.ps1
```

### Итоговые файлы релиза

После успешной сборки в `devices\yandex\build\release\` появятся:

- `station-arm64.zip` — полный пакет прошивки для 64-битных Яндекс Станций
- `station-armv7.zip` — полный пакет прошивки для 32-битных Яндекс Станций
- `jarvisd-arm64`, `jarvisd-armv7` — бинарники ядра для OTA-обновлений
- `rust-builds.json` — манифест версий
- `install.ps1`, `install.sh` — скрипты быстрой установки
- `SHA256SUMS` — контрольные суммы всех файлов

---

## 5. Частые проблемы на Windows

- **PowerShell запрещает запуск `.\build.ps1`**:
  выполните на текущую сессию:
  ```powershell
  Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
  ```
- **Ошибка поиска `libclang.dll` при сборке `armv7`**:
  установите LLVM и укажите путь явно:
  ```powershell
  $env:LIBCLANG_PATH = "C:\Program Files\LLVM\bin"
  ```
- **Ошибка `link.exe not found` при `cargo build`**:
  установите компонент *Desktop development with C++* через Visual Studio Installer и перезапустите PowerShell.
- **Сборка `jarvis-setup` не находит UI**:
  сначала обязательно выполните `npm run build:installer` в папке `devices\yandex` (или передайте путь через `$env:JARVIS_SETUP_UI`).
