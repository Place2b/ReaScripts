# Place2b Scripts

Скрипты для REAPER от Place2b. Ставятся и обновляются через ReaPack.

## Установка

1. Установить ReaPack: https://reapack.com
2. В REAPER: Extensions > ReaPack > Import repositories... и вставить ссылку:

   ```
   https://github.com/Place2b/ReaScripts/raw/main/index.xml
   ```

3. Extensions > ReaPack > Browse packages, найти нужный скрипт, Install, Apply.

## ReaFinder

Браузер трек-темплейтов, FX-цепочек, проектов и actions с прослушкой и stems.

Нужны ReaImGui 0.10+ и SWS Extension (оба есть в ReaPack в стандартном репозитории ReaTeam Extensions). js_ReaScriptAPI по желанию.

После установки в Actions появятся `ReaFinder.lua` и `p2b_ReaFinder_toggle.lua` (показать/спрятать окно, удобно повесить на F5). Подробности в [ReaFinder/README.md](ReaFinder/README.md).
