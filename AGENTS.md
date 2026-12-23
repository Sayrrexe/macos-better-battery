# Better Battery

Нативное приложение для строки меню macOS. `BatteryMonitor` использует один минутный таймер для окна и фоновых замеров. `DrainDetector` проверяет свежие показания IOKit, `ProcessSample` сравнивает счётчики CPU. В локальной истории остаются пять последних превышений без аргументов команд и заголовков окон.

После подтверждения расхода значок показывает «!» до сброса серии замеров, в том числе при заглушённых баннерах. Не сбрасывай кеш на каждом событии `effectiveAppearance` — установка картинки сама вызывает повторное событие. Каждому предупреждению нужен новый идентификатор, иначе macOS может тихо обновить старую запись.

## Сборка и проверка

На этом Mac с Command Line Tools и Swift 6.4 в SDK 27 не загрузился SwiftUIMacros. Для локальной проверки подошёл SDK 26.5.

```sh
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
swift build -c release --disable-sandbox --build-system native --sdk "$SDKROOT"
./script/test_average_drain.sh
./script/test_mascot_image_loading.sh
./script/test_segmented_contrast.sh
./script/test_drain_monitor.sh
./script/test_status_bar.sh
```

`test_status_bar.sh` требует графического сеанса macOS. На короткое время он создаёт кнопку в строке меню с тестовыми показаниями.

Локальная тестовая сборка запускается через `"dist/Better Battery Test.app/Contents/MacOS/Battary"`. У неё отдельные настройки и история. Обычная сборка `script/build_app.sh` заменяет `dist/Better Battery.app`, а `script/build_and_run.sh` останавливает все экземпляры Battary. Пуш в `main` публикует релиз.

## Осталось

- На M5 проверить нагрузку после реального сна и пробуждения, подключение адаптера и повторный баннер с выключенным фокусированием. Регрессия моделирует питание и сон, баннеры не отправляет.
- Откалибровать пороги 8 и 12 Вт и длительность 3 минуты по обычной работе на батарее.
