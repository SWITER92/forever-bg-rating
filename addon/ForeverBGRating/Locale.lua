local _, ns = ...

local L = {
  RES_WIN = "victory",
  RES_LOSS = "defeat",
  RES_LEFT = "left early (counts as a defeat)",
  RES_DRAW = "draw",
  RES_UNKNOWN = "result unknown",
  SOLO = "solo queue",
  GROUP = "group queue, not rated",
  QUEUE_UNKNOWN = "queue type unknown",
  RECORDED = "%s recorded: %s, %s. Battle #%d in your log.",
  CHAIN_OK = "log intact: %d battles.",
  CHAIN_BAD = "log broken at battle #%d. The site will not accept records from that point.",
  SUMMARY = "%s: %d wins, %d defeats, %d left early. Not exported yet: %d.",
  EXPORT_TITLE = "Forever BG Rating: export",
  EXPORT_HINT = "Press Ctrl+C, then paste it on the site: Download tab, \"upload manually\" at the bottom.",
  NOTHING_TO_EXPORT = "nothing new to export. Use /bgr export all to export the whole log.",
  HELP = "/bgr: window; /bgr summary: totals in chat; /bgr last: last 5 battles; /bgr export: new battles for the site; /bgr export all: whole log; /bgr check: check the log; /bgr minimap: show or hide the minimap button",
  IN_PROGRESS = "battle in progress on %s.",
  UI_TITLE = "Battleground Rating",
  ALLIANCE = "Alliance", HORDE = "Horde",
  ST_BATTLE = "In battle: %s", ST_BATTLE_R = "recorded at the end",
  ST_SOLO = "Solo queue: %s", ST_GROUP = "Group queue: %s", ST_CONFIRM = "Battle ready: %s",
  ST_RATED = "rated", ST_UNRATED = "not rated",
  ST_IDLE = "Not in a queue.",
  T_WIN = "Wins", T_LOSS = "Defeats", T_LEFT = "Left early", T_RATE = "Win rate",
  NOTE_SOLO = "Only solo-queue battles are counted here.",
  NOTE_GRP = "Solo battles only. %d group battles are not counted.",
  SEC_MAPS = "Battlegrounds", SEC_RECENT = "Recent battles",
  MAP_SUB = "%d battles, %d%% won",
  COL_DATE = "Date", COL_MAP = "Battleground", COL_RES = "Result",
  EMPTY_MAPS = "Play a solo battleground and your maps will show up here.",
  EMPTY_RECENT = "No battles yet.",
  TAG_SOLO = "solo", TAG_GROUP = "group",
  CHAIN_UI_OK = "Log intact", CHAIN_UI_PENDING = "New for manual export: %d",
  CHAIN_UI_BAD = "Log broken from battle #%d",
  BTN_EXPORT = "Export", BTN_CHECK = "Check", BTN_SELECT = "Select all",
  BIG_win = "Victory", BIG_loss = "Defeat", BIG_left = "Left early", BIG_draw = "Draw", BIG_unknown = "Battle recorded",
  TAG_RATED = "solo, counts for rating", TAG_UNRATED = "group, not rated",
  C_DMG = "damage", C_HEAL = "healing", C_PLACE = "#%s", C_TEAM = "on your team",
  C_KB = "killing blows", C_HK = "honorable", C_DEATHS = "deaths",
  TOAST_NOSTATS = "Scoreboard was not available for this battle.",
  TOAST_LEFT = "Counted as a defeat.",
  BIG_GROUPQ = "Group queue",
  GROUPQ_1 = "%s: this battle will not count for rating.",
  GROUPQ_2 = "Queue alone for the battle to count.",
  THS = "k", MLN = "m", MIN = " min",
  MM_LEFT = "Left-click: open the window", MM_RIGHT = "Right-click: export for the site",
}

if GetLocale() == "ruRU" then
  L.RES_WIN = "победа"
  L.RES_LOSS = "поражение"
  L.RES_LEFT = "выход из боя (считается поражением)"
  L.RES_DRAW = "ничья"
  L.RES_UNKNOWN = "итог неизвестен"
  L.SOLO = "соло-очередь"
  L.GROUP = "очередь группой, без рейтинга"
  L.QUEUE_UNKNOWN = "тип очереди неизвестен"
  L.RECORDED = "%s записан: %s, %s. Бой №%d в журнале."
  L.CHAIN_OK = "журнал цел: боёв %d."
  L.CHAIN_BAD = "журнал повреждён на бою №%d. Сайт не примет записи начиная с него."
  L.SUMMARY = "%s: побед %d, поражений %d, выходов из боя %d. Ещё не выгружено: %d."
  L.EXPORT_TITLE = "Forever BG Rating: выгрузка"
  L.EXPORT_HINT = "Нажми Ctrl+C, затем на сайте: «Скачать» → «Загрузить вручную»."
  L.NOTHING_TO_EXPORT = "новых боёв для выгрузки нет. Весь журнал: /bgr export all"
  L.HELP = "/bgr: окно; /bgr summary: итоги в чат; /bgr last: последние 5 боёв; /bgr export: новые бои для сайта; /bgr export all: весь журнал; /bgr check: проверить журнал; /bgr minimap: кнопка у миникарты"
  L.IN_PROGRESS = "идёт бой: %s."
  L.UI_TITLE = "Рейтинг полей боя"
  L.ALLIANCE, L.HORDE = "Альянс", "Орда"
  L.ST_BATTLE, L.ST_BATTLE_R = "Идёт бой: %s", "итог после боя"
  L.ST_SOLO, L.ST_GROUP, L.ST_CONFIRM = "Очередь соло: %s", "Очередь группой: %s", "Бой готов: %s"
  L.ST_RATED, L.ST_UNRATED = "в рейтинг", "без рейтинга"
  L.ST_IDLE = "Не в очереди."
  L.T_WIN, L.T_LOSS, L.T_LEFT, L.T_RATE = "Победы", "Поражения", "Выходы", "Доля побед"
  L.NOTE_SOLO = "Здесь считаются только бои из соло-очереди."
  L.NOTE_GRP = "Только соло-бои. В группе сыграно %d, они в рейтинг не идут."
  L.SEC_MAPS, L.SEC_RECENT = "Поля боя", "Последние бои"
  L.MAP_SUB = "боёв: %d, побед %d%%"
  L.COL_DATE, L.COL_MAP, L.COL_RES = "Дата", "Поле боя", "Итог"
  L.EMPTY_MAPS = "Сыграй бой из соло-очереди, и здесь появится статистика по картам."
  L.EMPTY_RECENT = "Боёв пока нет."
  L.TAG_SOLO, L.TAG_GROUP = "соло", "группа"
  L.CHAIN_UI_OK, L.CHAIN_UI_PENDING = "Журнал цел", "Новых для ручной выгрузки: %d"
  L.CHAIN_UI_BAD = "Журнал повреждён с боя №%d"
  L.BTN_EXPORT, L.BTN_CHECK, L.BTN_SELECT = "Выгрузить", "Проверить", "Выделить всё"
  L.BIG_win, L.BIG_loss, L.BIG_left, L.BIG_draw, L.BIG_unknown = "Победа", "Поражение", "Выход из боя", "Ничья", "Бой записан"
  L.TAG_RATED, L.TAG_UNRATED = "соло, идёт в рейтинг", "группа, без рейтинга"
  L.C_DMG, L.C_HEAL, L.C_PLACE, L.C_TEAM = "урон", "исцеление", "%s-й", "в команде"
  L.C_KB, L.C_HK, L.C_DEATHS = "убийств", "почётных", "смертей"
  L.TOAST_NOSTATS = "Таблица боя была недоступна."
  L.TOAST_LEFT = "Засчитано как поражение."
  L.BIG_GROUPQ = "Очередь группой"
  L.GROUPQ_1 = "%s: этот бой не пойдёт в рейтинг."
  L.GROUPQ_2 = "Чтобы бой засчитался, встань в очередь один."
  L.THS, L.MLN, L.MIN = " тыс.", " млн", " мин"
  L.MM_LEFT, L.MM_RIGHT = "Левый клик: открыть окно", "Правый клик: выгрузить для сайта"
end

ns.L = L
