script_name('FLIN NOVA')
script_version('0.17 Beta')
script_author('Air Brake')
local APP_VERSION='0.17 Beta'
local APP_BUILD=17
script_description('FLIN NOVA — личный помощник игрока Flin RP')

require 'lib.moonloader'
local imgui = require 'mimgui'
local ffi = require 'ffi'
local memory = require 'memory'
local encoding = require 'encoding'
local inicfg = require 'inicfg'
local vkeys = require 'vkeys'
local sampev = require 'lib.samp.events'
local fa = require 'fAwesome5'
local socketOk, socket = pcall(require, 'socket')
encoding.default = 'CP1251'
local cp1251 = encoding.UTF8
local u8 = function(text) return text end -- исходник UTF-8: для mimgui строки передаются без повторной конвертации
local new = imgui.new
local str = ffi.string

local suite={commandSent=function() end}
-- Постоянные работники создаются только из main и живут до выгрузки скрипта.
-- В обработчиках mimgui/сети и внутри другого задания новые LuaThread не создаются.
suite.async={queue={},workers={},serial=0,stopping=false,created=0}
function suite.spawn(fn,tag)
 local a=suite.async
 if a.stopping then return nil end
 assert(type(fn)=='function','Задание должно быть функцией')
 a.serial=a.serial+1
 local job={id=a.serial,fn=fn,tag=tag or 'task'}
 a.queue[#a.queue+1]=job
 return job.id
end
function suite.async.start()
 local a=suite.async
 if a.started then return end
 a.started=true;a.stopping=false
 for i=1,6 do
  local worker={index=i};a.workers[i]=worker
  -- Ссылка удерживается явно; тело работника не завершается после одного действия.
  worker.thread=lua_thread.create(function()
   while not a.stopping do
    local job=table.remove(a.queue,1)
    if job then
     worker.job=job.id
     local ok,trace=xpcall(job.fn,function()
      -- В журнал попадает только место сбоя, без команд, аргументов и паролей.
      return debug.traceback('[FLIN NOVA] Ошибка задания '..job.tag,2)
     end)
     worker.job=nil
     if not ok then
      print(trace)
      if suite.asyncFault then suite.asyncFault(job.tag) end
     end
    end
    wait(0)
   end
  end)
  a.created=a.created+1
 end
end

local configName = 'flin_player_helper'
local defaults = {
    main = {open_cmd='nova', open_key=121, accent_r=0.6863, accent_g=0.6078, accent_b=1.00, alpha=0.97, ru_layout=true, nova_branding=0},
    network = {reconnect=false, delay=5, max_attempts=5},
    login = {enabled=false, password='', keyword='пароль'},
    calc = {preview=true},
    favorites = {},
    daily = {date='', title1='Проверить транспорт', title2='Забрать награды', title3='Заглянуть на рынок', title4='Выполнить личную цель', title5='Проверить дом / бизнес', title6='Сделать перерыв'},
    reminders = {title1='Перерыв',seconds1=900,title2='Личная задача',seconds2=300,title3='Встреча',seconds3=600},
    ctime = {enabled=true, x=130, y=727, color_r=0.96, color_g=0.97, color_b=1.00, ms_r=0.96, ms_g=0.97, ms_b=1.00, font_size=18, font_index=1, format=3},
    binds = {
        enabled1=true, key1=0, alias1='healh', command1='/healme', title1='Аптечка / лечение',
        enabled2=true, key2=0, alias2='maskh', command2='/mask', title2='Маска',
        enabled3=true, key3=0, alias3='gpsh', command3='/gps', title3='Навигатор',
        enabled4=true, key4=0, alias4='animh', command4='/anim', title4='Анимации',
        enabled5=true, key5=0, alias5='carsh', command5='/cars', title5='Мой транспорт',
        enabled6=true, key6=0, alias6='invh', command6='/inv', title6='Инвентарь',
        enabled7=true, key7=0, alias7='passh', command7='/pass', title7='Паспорт',
        enabled8=true, key8=0, alias8='medh', command8='/medcard', title8='Медкарта'
    }
}
local cfg = inicfg.load(defaults, configName)
if not cfg then cfg = defaults end
cfg.calc = cfg.calc or defaults.calc
cfg.ctime = cfg.ctime or defaults.ctime
cfg.favorites = cfg.favorites or {}
cfg.daily = cfg.daily or defaults.daily
cfg.reminders = cfg.reminders or defaults.reminders
local function saveConfig() inicfg.save(cfg, configName) end
-- Однократно переводим настройки старого хелпера на согласованный бренд.
-- При следующих запусках пользовательские цвета и команда сохраняются.
local legacyOpenCommand=cfg.main.open_cmd
if tonumber(cfg.main.nova_branding)~=1 then
    cfg.main.open_cmd='nova'
    cfg.main.accent_r,cfg.main.accent_g,cfg.main.accent_b=0.6863,0.6078,1.00
    cfg.main.nova_branding=1
    saveConfig()
end

local open = new.bool(false)
local search = new.char[128]()
local timerInput = new.int(300)
local timerEnd = 0
local timerRunning = false
local activeTab = new.int(0)
local selected = new.int(0)
local accent = new.float[3](cfg.main.accent_r, cfg.main.accent_g, cfg.main.accent_b)
local alpha = new.float(cfg.main.alpha)
local ruLayoutEnabled = new.bool(cfg.main.ru_layout ~= false)
local calcPreviewEnabled = new.bool(cfg.calc.preview ~= false)
local ctimeEnabled = new.bool(cfg.ctime.enabled ~= false)
local ctimeFontSize = new.int(cfg.ctime.font_size or 18)
local ctimeFontIndex = new.int(math.max(1,math.min(11,tonumber(cfg.ctime.font_index) or 1)))
local ctimeFormat = new.int(math.max(1,math.min(3,tonumber(cfg.ctime.format) or 3)))
local ctimeColor = new.float[3](cfg.ctime.color_r or .96, cfg.ctime.color_g or .97, cfg.ctime.color_b or 1.0)
local ctimeMsColor = new.float[3](cfg.ctime.ms_r or .96, cfg.ctime.ms_g or .97, cfg.ctime.ms_b or 1.0)
local loginPassBuf = new.char[128](cfg.login.password or '')
local loginKeyBuf = new.char[64](cfg.login.keyword or 'пароль')
local loginEnabled = new.bool(cfg.login.enabled)
local reconnectEnabled = new.bool(cfg.network.reconnect)
local reconnectDelay = new.int(cfg.network.delay)
local reconnectMax = new.int(cfg.network.max_attempts)
local capture = {kind='', index=0}
local openCmdBuf = new.char[32](cfg.main.open_cmd)
local bindBuffers = {}
local notifyText, notifyUntil = '', 0
local net = {wasConnected=false, ip=nil, port=nil, tries=0, pending=false, nextAt=0, busy=false}
local cefLoginAt = {}
local calcOverlayValue = ''
local ctimeMoveMode = false
local ctimeMoveOrigin
local calcOverlay, moveCursorFrame
local ctimeFontHandle, ctimeFontKey
local ctimeFontLoaded, ctimeFontPending = {}, {}
local ctimeFontRevision = 0
local sessionStarted = os.time()
local favoritesOnly = new.bool(false)
local targetId = new.int(0)
local dailyChecks, dailyTitles, reminderSlots = {}, {}, {}
local notes = new.char[8192]()
local notesPath = getWorkingDirectory() .. '\\config\\flin_helper_notes.txt'
local notesDirtyAt, notesSaved = nil, true
local pendingChat = false
local uiFonts = {}
local novaLogo
local novaLogoPath=getWorkingDirectory() .. '\\resource\\flin_nova\\logo.png'
local lastHelperTick = 0
for i=1,6 do
    dailyChecks[i] = new.bool(cfg.daily['done'..i] == true)
    dailyTitles[i] = new.char[128](cfg.daily['title'..i] or defaults.daily['title'..i])
end
for i=1,3 do
    reminderSlots[i] = {title=new.char[96](cfg.reminders['title'..i] or defaults.reminders['title'..i]), seconds=new.int(tonumber(cfg.reminders['seconds'..i]) or defaults.reminders['seconds'..i]), running=false, ends=0, total=0}
end

local bindTitles = {}
local bindEnabled = {}
for i=1,8 do
    bindTitles[i] = new.char[48](cfg.binds['title'..i] or '')
    bindEnabled[i] = new.bool(cfg.binds['enabled'..i])
    bindBuffers[i] = {alias=new.char[32](cfg.binds['alias'..i] or ''), command=new.char[128](cfg.binds['command'..i] or '')}
end

local categories = {'Все','Общие','Общение','Транспорт','Дом','Бизнес'}
local commands = {
 {c=1,n='/mm, /menu',d='Главное меню сервера'}, {c=1,n='/gps',d='Навигатор'}, {c=1,n='/pay [ID] [сумма]',d='Передать деньги игроку'},
 {c=1,n='/mask',d='Надеть или снять маску'}, {c=1,n='/leavejob',d='Уйти с работы'}, {c=1,n='/ad [текст]',d='Подать объявление'},
 {c=1,n='/healme',d='Использовать аптечку'}, {c=1,n='/id [ник]',d='Найти ID по нику'}, {c=1,n='/number [ID]',d='Узнать номер телефона'},
 {c=1,n='/pass',d='Паспорт'}, {c=1,n='/medcard',d='Медицинская карта'}, {c=1,n='/inv',d='Инвентарь'}, {c=1,n='/acc',d='Аксессуары'},
 {c=1,n='/costume',d='Костюмы'}, {c=1,n='/bp',d='Боевой пропуск'}, {c=1,n='/leaders',d='Лидеры'}, {c=1,n='/zams',d='Заместители'},
 {c=1,n='/vacancy',d='Вакансии'}, {c=1,n='/myskill',d='Навыки'}, {c=1,n='/referals',d='Рефералы'}, {c=1,n='/freelance',d='Биржа труда'},
 {c=1,n='/robbing',d='Ограбления'}, {c=1,n='/pacifistinfo',d='Информация о режиме пацифиста'}, {c=1,n='/findhouse [ID]',d='Найти дом игрока (платно)'},
 {c=1,n='/findbiz [ID]',d='Найти бизнес игрока (платно)'}, {c=1,n='/license',d='Лицензии'}, {c=1,n='/anim',d='Анимации'},
 {c=1,n='/animlist',d='Список анимаций'}, {c=1,n='/clist',d='Цвет ника'}, {c=1,n='/hi [ID]',d='Поздороваться'}, {c=1,n='/dir',d='Справочник'},
 {c=1,n='/wbook',d='Трудовая книжка'}, {c=1,n='/statsradio',d='Статистика радио'}, {c=1,n='/sellmyskin',d='Продать одежду'},
 {c=1,n='/radiostation',d='Радиостанция'}, {c=1,n='/trade [ID]',d='Предложить обмен'}, {c=1,n='/sellsim [ID]',d='Продать SIM'},
 {c=1,n='/changesim [ID]',d='Обмен SIM'}, {c=1,n='/music',d='Музыкальный проигрыватель'}, {c=1,n='/play',d='Наушники'},
 {c=1,n='/v [текст]',d='VIP-чат'}, {c=1,n='/fj [текст], /fjb [текст]',d='Рабочий чат'},
 {c=2,n='/phone',d='Телефон'}, {c=2,n='/changephone',d='Сменить активный телефон'}, {c=2,n='/sms [ID] [текст]',d='SMS'},
 {c=2,n='/me [действие]',d='RP-действие'}, {c=2,n='/do [описание]',d='RP-описание'}, {c=2,n='/todo [текст]',d='RP-действие с репликой'},
 {c=2,n='/try [действие]',d='Попытка с результатом'}, {c=2,n='/s [текст]',d='Крикнуть'}, {c=2,n='/w [текст]',d='Шёпот'},
 {c=2,n='/ame [текст]',d='Короткая отыгровка'}, {c=2,n='/ab [текст]',d='RP-отыгровка'}, {c=2,n='/blind, /unblind',d='Повязка'},
 {c=2,n='/pame [текст], /pameoff, /mypame',d='Описание персонажа'},
 {c=3,n='/cars',d='Управление транспортом'}, {c=3,n='/boot',d='Багажник'}, {c=3,n='/park',d='Припарковать транспорт'},
 {c=3,n='/light, /l',d='Фары'}, {c=3,n='/carpass',d='Документы на транспорт'}, {c=3,n='/sellmycar, /sellcar',d='Продажа транспорта'},
 {c=3,n='/findcar',d='Найти личный транспорт'}, {c=3,n='/afindcar',d='Найти арендованный транспорт'}, {c=3,n='/enter, /exit',d='Войти или выйти'},
 {c=3,n='/key [ID]',d='Выдать временный ключ'}, {c=3,n='/lock [1/2/3]',d='Открыть или закрыть авто'}, {c=3,n='/fixcar',d='Доставить транспорт к себе'},
 {c=3,n='/carmenu',d='Меню транспорта'}, {c=3,n='/changecar',d='Обменять транспорт'}, {c=3,n='/limit [скорость]',d='Ограничитель скорости'},
 {c=3,n='/fuel',d='Заправка'}, {c=3,n='/repaircar, /rcar',d='Ремонт транспорта'}, {c=3,n='/pour',d='Топливо из канистры'},
 {c=3,n='/changevehnum, /sellvehnum',d='Действия с номером'}, {c=3,n='/unrent',d='Отказаться от аренды'}, {c=3,n='/radio',d='Автомобильная акустика'},
 {c=3,n='/ipremium',d='Premium для транспорта'}, {c=3,n='/start',d='Рабочий день на личном транспорте'},
 {c=4,n='/house',d='Меню дома'}, {c=4,n='/invhouse',d='Инвентарь дома'}, {c=4,n='/garden',d='Сад'}, {c=4,n='/panel',d='Солнечные панели'}, {c=4,n='/reshouse',d='Грядки'},
 {c=5,n='/bizmenu',d='Меню бизнеса'}, {c=5,n='/sellmybiz',d='Продать бизнес'}
}

local function lowerUtf8(s)
    s = string.lower(s or '')
    local map={{'А','а'},{'Б','б'},{'В','в'},{'Г','г'},{'Д','д'},{'Е','е'},{'Ё','ё'},{'Ж','ж'},{'З','з'},{'И','и'},{'Й','й'},{'К','к'},{'Л','л'},{'М','м'},{'Н','н'},{'О','о'},{'П','п'},{'Р','р'},{'С','с'},{'Т','т'},{'У','у'},{'Ф','ф'},{'Х','х'},{'Ц','ц'},{'Ч','ч'},{'Ш','ш'},{'Щ','щ'},{'Ъ','ъ'},{'Ы','ы'},{'Ь','ь'},{'Э','э'},{'Ю','ю'},{'Я','я'}}
    for _,p in ipairs(map) do s=s:gsub(p[1],p[2]) end
    return s
end
local function message(text) sampAddChatMessage(cp1251:decode('{AF9BFF}[FLIN NOVA]{FFFFFF} '..text), -1) end
local function toast(text) notifyText=text; notifyUntil=os.clock()+2 end

local ctimeFontDir = getGameDirectory() .. '\\moonloader\\fonts\\ctime'
local ctimeFontPackages = {
    {name='Lato', file='Lato-Regular.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/lato/Lato-Regular.ttf', license='Lato-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/lato/OFL.txt'},
    {name='Open Sans', file='OpenSans-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/opensans/OpenSans%5Bwdth,wght%5D.ttf', license='OpenSans-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/opensans/OFL.txt'},
    {name='IBM Plex Mono', file='IBMPlexMono-Regular.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/ibmplexmono/IBMPlexMono-Regular.ttf', license='IBMPlexMono-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/ibmplexmono/OFL.txt'},
    {name='Roboto', file='Roboto-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/roboto/Roboto%5Bwdth,wght%5D.ttf', license='Roboto-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/roboto/OFL.txt'},
    {name='Montserrat', file='Montserrat-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/montserrat/Montserrat%5Bwght%5D.ttf', license='Montserrat-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/montserrat/OFL.txt'},
    {name='Oswald', file='Oswald-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/oswald/Oswald%5Bwght%5D.ttf', license='Oswald-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/oswald/OFL.txt'},
    {name='Lora', file='Lora-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/lora/Lora%5Bwght%5D.ttf', license='Lora-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/lora/OFL.txt'},
    {name='Noto Sans', file='NotoSans-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/notosans/NotoSans%5Bwdth,wght%5D.ttf', license='NotoSans-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/notosans/OFL.txt'},
    {name='Source Code Pro', file='SourceCodePro-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/sourcecodepro/SourceCodePro%5Bwght%5D.ttf', license='SourceCodePro-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/sourcecodepro/OFL.txt'},
    {name='Playfair Display', file='PlayfairDisplay-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/playfairdisplay/PlayfairDisplay%5Bwght%5D.ttf', license='PlayfairDisplay-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/playfairdisplay/OFL.txt'},
    {name='Nunito', file='Nunito-Variable.ttf', url='https://raw.githubusercontent.com/google/fonts/main/ofl/nunito/Nunito%5Bwght%5D.ttf', license='Nunito-OFL.txt', licenseUrl='https://raw.githubusercontent.com/google/fonts/main/ofl/nunito/OFL.txt'}
}
pcall(ffi.cdef, 'int __stdcall AddFontResourceExA(const char* name, unsigned long flags, void* reserved);')
local gdiOk, gdi32 = pcall(ffi.load, 'gdi32')
local function registerCtimeFont(package)
    local path = ctimeFontDir .. '\\' .. package.file
    if not gdiOk or not doesFileExist(path) then return false end
    local ok, count = pcall(function() return gdi32.AddFontResourceExA(path, 0x10, nil) end)
    if ok and count and count > 0 then
        ctimeFontLoaded[package.name] = true
        ctimeFontRevision = ctimeFontRevision + 1
        ctimeFontKey = nil
        return true
    end
    return false
end
local function ensureCtimeFonts()
    pcall(createDirectory, ctimeFontDir)
    for _, package in ipairs(ctimeFontPackages) do
        local fontPath = ctimeFontDir .. '\\' .. package.file
        local licensePath = ctimeFontDir .. '\\' .. package.license
        if not ctimeFontLoaded[package.name] then
            if doesFileExist(fontPath) then
                registerCtimeFont(package)
            elseif not ctimeFontPending[package.file] then
                ctimeFontPending[package.file] = true
                local ok = pcall(downloadUrlToFile, package.url, fontPath, function(_, status)
                    if status == 6 then
                        ctimeFontPending[package.file] = nil
                        if registerCtimeFont(package) then
                            toast('Шрифт CTime загружен: ' .. package.name)
                        else
                            toast('Не удалось подключить шрифт: ' .. package.name)
                        end
                    end
                end)
                if not ok then ctimeFontPending[package.file] = nil end
            end
        end
        if not doesFileExist(licensePath) then
            pcall(downloadUrlToFile, package.licenseUrl, licensePath, function() end)
        end
    end
end
local function setOpenCommand(name)
    name = (name or ''):lower():gsub('[^%w_]', '')
    if name == '' then return false end
    local old = cfg.main.open_cmd
    if old and old ~= name and type(sampUnregisterChatCommand)=='function' then pcall(sampUnregisterChatCommand, old) end
    cfg.main.open_cmd = name
    sampRegisterChatCommand(name, function() if suite.toggleMenu then suite.toggleMenu() else open[0]=not open[0] end end)
    return true
end
local function sendAction(text)
    text = (text or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if text == '' then return end
    if type(sampSendChat)=='function' then sampSendChat(cp1251:decode(text)) end
end
local function runBind(i)
    if cfg.binds['enabled'..i] then sendAction(cfg.binds['command'..i]) end
end
-- Подставляет команду в поле ввода, чтобы игрок сам заполнил аргументы.
local function prepareChat(text)
    if pendingChat or sampGetGamestate()~=3 then return end
    pendingChat=true
    open[0]=false
    suite.spawn(function()
        wait(100)
        if sampGetGamestate()==3 then
            sampSetChatInputEnabled(true)
            sampSetChatInputText(cp1251:decode(text))
        end
        pendingChat=false
    end, 'prepare_chat')
end
local function commandText(item)
    return ((item.n:match('^(/[%w_]+)') or item.n)..' ')
end
local function saveNotes()
    pcall(createDirectory,getWorkingDirectory() .. '\\config')
    local f=io.open(notesPath,'wb')
    if not f then toast('Не удалось сохранить заметки'); return false end
    f:write(str(notes)); f:close()
    notesDirtyAt=nil; notesSaved=true
    return true
end
local function refreshDaily()
    local today=os.date('%Y-%m-%d')
    if cfg.daily.date~=today then
        cfg.daily.date=today
        for i=1,6 do cfg.daily['done'..i]=false; dailyChecks[i][0]=false end
        saveConfig()
    end
end
local function startReminder(i)
    local slot=reminderSlots[i]
    slot.total=math.max(1,math.min(86400,slot.seconds[0]))
    slot.seconds[0]=slot.total; slot.ends=os.time()+slot.total; slot.running=true
    cfg.reminders['title'..i]=str(slot.title)
    cfg.reminders['seconds'..i]=slot.total
    if i==1 then timerInput[0]=slot.total; timerEnd=slot.ends; timerRunning=true end
    saveConfig(); toast('Напоминание запущено: '..str(slot.title))
end
local function helperTick()
    local now=os.time()
    if now==lastHelperTick then return end
    lastHelperTick=now
    refreshDaily()
    if notesDirtyAt and os.clock()-notesDirtyAt>1 then saveNotes() end
    for i,slot in ipairs(reminderSlots) do
        if slot.running and os.time()>=slot.ends then
            slot.running=false
            if i==1 then timerRunning=false end
            local text='Напоминание: '..str(slot.title)
            toast(text)
            if sampGetGamestate()==3 then message(text) end
        end
    end
end
local function registerBindCommands()
    for i=1,8 do
        local alias=cfg.binds['alias'..i]
        if alias and alias~='' then
            if type(sampUnregisterChatCommand)=='function' then pcall(sampUnregisterChatCommand, alias) end
            local idx=i
            sampRegisterChatCommand(alias, function() runBind(idx) end)
        end
    end
end

-- Переводит только имя чат-команды, набранное в русской раскладке.
-- Аргументы (ник, сообщение и т. п.) остаются без изменений.
local ruCommandMap = {}
do
    local ruLow = cp1251:decode('йцукенгшщзхъфывапролджэячсмитьбюё')
    local ruUp = cp1251:decode('ЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ')
    local enLow = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`"
    for i = 1, #enLow do
        local key = ruLow:byte(i)
        local upperKey = ruUp:byte(i)
        if key then ruCommandMap[key] = enLow:sub(i, i) end
        if upperKey then ruCommandMap[upperKey] = enLow:sub(i, i) end
    end
end
local function fixRussianLayoutCommand(text)
    if not ruLayoutEnabled[0] then return nil end
    local prefix, word, rest = (text or ''):match('^([%./])(%S+)(.*)$')
    if not prefix then return nil end
    local converted, changed = {}, false
    for i = 1, #word do
        local byte = word:byte(i)
        local mapped = ruCommandMap[byte]
        if mapped then
            if not mapped:match('^[a-z]$') then return nil end
            converted[#converted + 1] = mapped
            changed = true
        elseif (byte >= 48 and byte <= 57) or byte == 95 then
            converted[#converted + 1] = string.char(byte)
        else
            return nil
        end
    end
    if not changed then return nil end
    return '/' .. table.concat(converted) .. rest
end
local function resendFixedCommand(command)
    suite.spawn(function()
        wait(0)
        sampSendChat(command)
    end, 'layout')
end
function sampev.onSendChat(text)
    if not text or text:sub(1, 1) ~= '.' then return end
    local fixed = fixRussianLayoutCommand(text)
    if fixed then resendFixedCommand(fixed); return false end
end
function sampev.onSendCommand(text)
    local fixed = fixRussianLayoutCommand(text)
    if fixed then resendFixedCommand(fixed); return false end
end

local function calculate(expr)
    local pos=1
    local function skip() while expr:sub(pos,pos):match('%s') do pos=pos+1 end end
    local parseExpr,parseTerm,parseAtom
    parseAtom=function()
        skip(); local ch=expr:sub(pos,pos)
        if ch=='(' then pos=pos+1; local v=parseExpr(); skip(); if expr:sub(pos,pos)~=')' then error(')') end; pos=pos+1; return v end
        if ch=='-' then pos=pos+1; return -parseAtom() end
        local a,b=expr:find('%d+%.?%d*',pos)
        if not a or a~=pos then error('число') end
        local n=tonumber(expr:sub(a,b)); pos=b+1; return n
    end
    parseTerm=function()
        local v=parseAtom()
        while true do skip(); local op=expr:sub(pos,pos); if op~='*' and op~='/' then break end; pos=pos+1; local r=parseAtom(); if op=='/' and r==0 then error('деление на ноль') end; v=op=='*' and v*r or v/r end
        return v
    end
    parseExpr=function()
        local v=parseTerm()
        while true do skip(); local op=expr:sub(pos,pos); if op~='+' and op~='-' then break end; pos=pos+1; local r=parseTerm(); v=op=='+' and v+r or v-r end
        return v
    end
    local ok,result=pcall(parseExpr)
    skip(); if not ok or pos<=#expr then return nil end
    return result
end

local function style()
if suite.inRender then suite.pendingTheme=true;return end
local s=imgui.GetStyle();local c=imgui.Col
local function tone(base,mix,a)return imgui.ImVec4(base+accent[0]*mix,base+accent[1]*mix,base+accent[2]*mix,a or 1)end
s.WindowRounding=18;s.ChildRounding=14;s.FrameRounding=16;s.PopupRounding=12;s.ScrollbarRounding=8;s.GrabRounding=12
s.WindowPadding=imgui.ImVec2(12,12);s.FramePadding=imgui.ImVec2(10,6);s.ItemSpacing=imgui.ImVec2(10,8);s.ItemInnerSpacing=imgui.ImVec2(7,5)
s.AntiAliasedLines=true;s.AntiAliasedFill=true
s.WindowBorderSize=0;s.ChildBorderSize=0;s.FrameBorderSize=0;s.ScrollbarSize=6;s.GrabMinSize=13
s.Colors[c.WindowBg]=tone(.032,.065,alpha[0]);s.Colors[c.ChildBg]=tone(.052,.075);s.Colors[c.PopupBg]=tone(.078,.11)
s.Colors[c.Text]=imgui.ImVec4(.93,.94,.97,1);s.Colors[c.TextDisabled]=tone(.53,.10)
s.Colors[c.Border]=tone(.20,.14,.65);s.Colors[c.Separator]=tone(.20,.14,.55)
s.Colors[c.FrameBg]=tone(.075,.105);s.Colors[c.FrameBgHovered]=tone(.11,.14);s.Colors[c.FrameBgActive]=tone(.14,.18)
s.Colors[c.Button]=tone(.095,.16);s.Colors[c.ButtonHovered]=tone(.13,.22);s.Colors[c.ButtonActive]=tone(.16,.29)
s.Colors[c.Header]=tone(.09,.21);s.Colors[c.HeaderHovered]=tone(.13,.27);s.Colors[c.HeaderActive]=tone(.14,.34)
s.Colors[c.CheckMark]=imgui.ImVec4(accent[0],accent[1],accent[2],1)
s.Colors[c.SliderGrab]=imgui.ImVec4(accent[0],accent[1],accent[2],1);s.Colors[c.SliderGrabActive]=tone(.18,.8)
s.Colors[c.ScrollbarBg]=imgui.ImVec4(0,0,0,0);s.Colors[c.ScrollbarGrab]=tone(.23,.24,.7);s.Colors[c.ScrollbarGrabHovered]=tone(.31,.3,.9);s.Colors[c.ScrollbarGrabActive]=tone(.4,.36)
s.Colors[c.TitleBg]=tone(.055,.09);s.Colors[c.TitleBgActive]=tone(.08,.14);s.Colors[c.TitleBgCollapsed]=tone(.045,.07)
s.Colors[c.TextSelectedBg]=imgui.ImVec4(accent[0],accent[1],accent[2],.30)
pcall(function()s.CellPadding=imgui.ImVec2(10,8)end)
suite.pendingTheme=false
if suite.themeChanged then suite.themeChanged() end

end
local iconGlyphRanges = ffi.new('ImWchar[3]', 0xf000, 0xf8ff, 0)
local uiGlyphRanges
local iconFontPath = getGameDirectory() .. '\\moonloader\\lib\\fa-solid-900.ttf'
local ctimeFontNames={'Lato','Open Sans','IBM Plex Mono','Roboto','Montserrat','Oswald','Lora','Noto Sans','Source Code Pro','Playfair Display','Nunito'}
local ctimeFontFaces={'Lato','Open Sans','IBM Plex Mono','Roboto','Montserrat','Oswald','Lora','Noto Sans','Source Code Pro','Playfair Display','Nunito'}
imgui.OnInitialize(function()
    style()
    if doesFileExist(novaLogoPath) then
        local ok,texture=pcall(imgui.CreateTextureFromFile,novaLogoPath)
        if ok then novaLogo=texture end
    end
    local atlas=imgui.GetIO().Fonts
    local builder=imgui.ImFontGlyphRangesBuilder()
    builder:AddRanges(atlas:GetGlyphRangesCyrillic()); builder:AddText('…•—–·●○')
    uiGlyphRanges=imgui.ImVector_ImWchar(); builder:BuildRanges(uiGlyphRanges)
    local fontFile=getWorkingDirectory()..'\\resource\\flin_nova\\SF-Pro-Expanded-Black.ttf'
    if not doesFileExist(fontFile) then fontFile=getFolderPath(0x14)..'\\segoeui.ttf' end
    local function loadFont(size,icons)
        local font=atlas:AddFontFromFileTTF(fontFile,size,nil,uiGlyphRanges[0].Data)
        if icons and doesFileExist(iconFontPath) then
            local config=imgui.ImFontConfig();config.MergeMode=true;config.PixelSnapH=true
            atlas:AddFontFromFileTTF(iconFontPath,size,config,iconGlyphRanges)
        end
        return font
    end
    uiFonts.body=loadFont(13,true);imgui.GetIO().FontDefault=uiFonts.body
    local brandFontPath=getWorkingDirectory()..'\\resource\\flin_nova\\fa-brands-400.ttf'
    if doesFileExist(brandFontPath) then
        local config=imgui.ImFontConfig();config.MergeMode=true;config.PixelSnapH=true
        atlas:AddFontFromFileTTF(brandFontPath,13,config,iconGlyphRanges);uiFonts.brands=true
    end
    uiFonts.small=loadFont(11,false);uiFonts.footer=loadFont(10,false)
    uiFonts.title=loadFont(21,true);uiFonts.heading=loadFont(15,true)
    uiFonts.ruleTitle=loadFont(20,false);uiFonts.ruleHeading=loadFont(17,false)
    uiFonts.rulePoint=loadFont(14,false);uiFonts.ruleBody=loadFont(13,false)
    uiFonts.statsValue=loadFont(24,true);uiFonts.statsLabel=loadFont(12,true)

end)

local palettes = {
    {'Оранжевая',1.00,.65,0.00}, {'Синяя',.25,.60,1.00}, {'Зелёная',.30,.80,.40},
    {'Фиолетовая',.6863,.6078,1.00}, {'Красная',.95,.30,.30}
}
local function usePalette(p)
    accent[0],accent[1],accent[2]=p[2],p[3],p[4]
    cfg.main.accent_r,cfg.main.accent_g,cfg.main.accent_b=accent[0],accent[1],accent[2]
    saveConfig(); style()
end
local function reconnectNow()
    if net.busy then toast('Переподключение уже выполняется'); return end
    local ip,port=net.ip,net.port
    if sampGetGamestate()==3 then
        local currentIp,currentPort=sampGetCurrentServerAddress()
        if currentIp and currentIp~='' then ip,port=currentIp,currentPort; net.ip,net.port=ip,port end
    end
    if not ip or ip=='' or not port then toast('Не удалось определить последний сервер'); return end

    -- Ставим блокировку до создания потока, чтобы команда и автореконнект не стартовали одновременно.
    net.busy=true
    suite.spawn(function()
        local wasConnected=sampGetGamestate()==3
        if wasConnected then
            local ok=pcall(sampDisconnectWithReason,false)
            if not ok then net.busy=false; toast('Не удалось отключиться от сервера'); return end
            local deadline=os.clock()+10
            while sampGetGamestate()==3 and os.clock()<deadline do wait(100) end
            if sampGetGamestate()==3 then
                net.busy=false
                toast('SA-MP не завершил отключение; реконнект отменён')
                return
            end
            -- Даём клиенту завершить очистку старой сессии перед новым подключением.
            wait(1800)
        else
            wait(700)
        end
        local ok=pcall(sampConnectToServer,ip,port)
        if not ok then toast('Вызов подключения завершился ошибкой') end
        wait(1200)
        net.busy=false
    end, 'reconnect')
end
local cefOrgBridge={}
local function readPacketBytes(bs)
    local old=raknetBitStreamGetReadOffset(bs)
    local ok,result=pcall(function()
        raknetBitStreamResetReadPointer(bs)
        local count=math.min(raknetBitStreamGetNumberOfBytesUsed(bs),65536)
        local bytes={}
        for i=1,count do bytes[i]=raknetBitStreamReadInt8(bs)%256 end
        return bytes
    end)
    pcall(raknetBitStreamSetReadOffset,bs,old)
    if ok then return result end
end
local function parseFlinCefDialog(bytes)
    -- Формат Flin: [251][0x71:u32][id:u16][style:u8][title:u8+bytes][button1:u8+bytes][button2:u8+bytes][text:u16+bytes]
    if not bytes or bytes[1]~=251 or bytes[2]~=0x71 or bytes[3]~=0 or bytes[4]~=0 or bytes[5]~=0 then return end
    local pos=6
    local function takeByte()
        local value=bytes[pos]
        if value==nil then error('unexpected end') end
        pos=pos+1
        return value
    end
    local function takeString(length)
        if length<0 or length>65535 or pos+length-1>#bytes then error('invalid string length') end
        local out={}
        for i=pos,pos+length-1 do out[#out+1]=string.char(bytes[i]) end
        pos=pos+length
        return table.concat(out)
    end
    local ok,dialog=pcall(function()
        local id=takeByte()+takeByte()*256
        local style=takeByte()
        local title=takeString(takeByte())
        local button1=takeString(takeByte())
        local button2=takeString(takeByte())
        local textLength=takeByte()+takeByte()*256
        local text=takeString(textLength)
        return {id=id,style=style,title=title,button1=button1,button2=button2,text=text}
    end)
    if ok then return dialog end
end
local function utf8FromGame(text)
    text=text or ''
    local i,valid=1,true
    while i<=#text do
        local b=text:byte(i);local n=0
        if b<128 then n=0 elseif b>=194 and b<=223 then n=1 elseif b>=224 and b<=239 then n=2 elseif b>=240 and b<=244 then n=3 else valid=false;break end
        if i+n>#text then valid=false;break end
        for j=1,n do local c=text:byte(i+j);if c<128 or c>191 then valid=false;break end end
        if not valid then break end
        if n>=2 then local c=text:byte(i+1);if (b==224 and c<160) or (b==237 and c>=160) or (b==240 and c<144) or (b==244 and c>=144) then valid=false;break end end
        i=i+n+1
    end
    if valid then return text end
    local ok,value=pcall(function() return cp1251:encode(text) end)
    return ok and value or text
end
local function handleCefLogin(dialog)
    if not dialog or (dialog.style~=1 and dialog.style~=3) then return end
    local password=cfg.login.password or ''
    if not cfg.login.enabled or password=='' then return end
    local titleText=(dialog.title or '')..' '..(dialog.text or '')
    local readable=lowerUtf8(utf8FromGame(titleText))
    local rawReadable=lowerUtf8(titleText)
    local admin=readable:find('администратор',1,true) or readable:find('admin',1,true)
    if admin then return end
    local key=lowerUtf8(str(loginKeyBuf))
    local matches=(key~='' and (readable:find(key,1,true) or rawReadable:find(key,1,true)))
    if not matches then
        matches=readable:find('авторизаци',1,true) or rawReadable:find('авторизаци',1,true)
            or readable:find('password',1,true) or rawReadable:find('password',1,true)
            or readable:find('пароль',1,true) or rawReadable:find('пароль',1,true)
    end
    if not matches then return end
    if os.clock()-(cefLoginAt[dialog.id] or -100)<15 then return end
    cefLoginAt[dialog.id]=os.clock()
    local nextButton=1
    local b1=lowerUtf8(utf8FromGame(dialog.button1))
    local b2=lowerUtf8(utf8FromGame(dialog.button2))
    if not (b1:find('далее',1,true) or b1:find('войти',1,true) or b1:find('продолж',1,true))
        and (b2:find('далее',1,true) or b2:find('войти',1,true) or b2:find('продолж',1,true)) then
        nextButton=0
    end
    toast('CEF-форма входа найдена; отправляю пароль аккаунта')
    suite.spawn(function()
        wait(500)
        if sampGetGamestate()==3 then
            sampSendDialogResponse(dialog.id,nextButton,-1,cp1251:decode(password))
        end
    end, 'login')
end
function onReceivePacket(packetId,bitStream)
    if packetId~=251 then return end
    local bytes=readPacketBytes(bitStream)
    if cefOrgBridge.statsPacket then cefOrgBridge.statsPacket(bytes)end
    local dialog=parseFlinCefDialog(bytes)
    if dialog then
        handleCefLogin(dialog)
        if cefOrgBridge.dialog and cefOrgBridge.dialog(dialog) then return false end
    elseif cefOrgBridge.packet then cefOrgBridge.packet(bytes) end
end
function sampev.onShowDialog(dialogId,dialogStyle,title,button1,button2,text)
    if not cfg.login.enabled or cfg.login.password=='' or (dialogStyle~=1 and dialogStyle~=3) then return end
    local keyword=lowerUtf8(str(loginKeyBuf))
    if keyword=='' then return end
    local ok,content=pcall(function() return cp1251:encode((title or '')..' '..(text or '')) end)
    if not ok or not lowerUtf8(content):find(keyword,1,true) then return end
    local pass=cfg.login.password
    suite.spawn(function()
        wait(500)
        if sampGetGamestate()~=3 then return end
        sampSendDialogResponse(dialogId,1,-1,cp1251:decode(pass))
    end, 'login')
    return false
end
local function networkTick()
    local gs=sampGetGamestate()
    if gs==3 then
        local ip,port=sampGetCurrentServerAddress()
        if ip and ip~='' then net.ip,net.port=ip,port end
        net.wasConnected=true; net.tries=0; net.pending=false
        return
    end
    if not cfg.network.reconnect or not net.wasConnected or net.busy or net.tries>=cfg.network.max_attempts then return end
    local now=os.clock()
    if not net.pending then net.pending=true; net.nextAt=now+math.max(1,cfg.network.delay) end
    if now>=net.nextAt then
        net.tries=net.tries+1; toast(string.format('Переподключение %d/%d',net.tries,cfg.network.max_attempts))
        reconnectNow(); net.nextAt=now+15
    end
end
-- Визуальный слой: размеры считаются по доступной области текущего окна.
local ui = {navFade={}, muted=imgui.ImVec4(.50,.58,.68,1), text=imgui.ImVec4(.90,.93,.97,1)}

pcall(ffi.cdef, 'void* __stdcall ShellExecuteA(void* hwnd, const char* operation, const char* file, const char* parameters, const char* directory, int show);')
local novaShellOk,novaShell=pcall(ffi.load,'shell32')
function ui.openUrl(url)
    if type(url)~='string' then return end
    if url~='https://t.me/flin_nova' and url~='https://www.youtube.com/@air_brake' and not url:match('^https://flin%-rp%.online/forum/[%w%-%._/#?=&]+$') then return end
    if not novaShellOk then toast('Не удалось открыть ссылку');return end
    local ok,value=pcall(function() return tonumber(ffi.cast('intptr_t',novaShell.ShellExecuteA(nil,'open',url,nil,nil,1))) end)
    if not ok or not value or value<=32 then toast('Не удалось открыть ссылку') end
end
function ui.small(text)
    if uiFonts.small then imgui.PushFont(uiFonts.small) end
    ui.wrapped(text,imgui.ImVec4(.47,.50,.57,1))
    if uiFonts.small then imgui.PopFont() end
end
function ui.footer()
    if uiFonts.small then imgui.PushFont(uiFonts.small) end
    imgui.PushStyleColor(imgui.Col.Text,imgui.ImVec4(.43,.46,.52,1))
    imgui.TextUnformatted('FLIN NOVA '..APP_VERSION..'  ·  ')
    imgui.SameLine(0,0)
    imgui.TextUnformatted('t.me/flin_nova')
    if imgui.IsItemHovered() then imgui.SetTooltip('Telegram-канал FLIN NOVA') end
    if imgui.IsItemClicked(0) then ui.openUrl('https://t.me/flin_nova') end
    imgui.PopStyleColor()
    if uiFonts.small then imgui.PopFont() end
end
function ui.about()
    ui.card('about_identity',0,imgui.GetContentRegionAvail().x<480 and 157 or 132)
    if novaLogo then imgui.Image(novaLogo,imgui.ImVec2(58,58));imgui.SameLine(0,16) end
    imgui.BeginGroup()
    ui.heading('FLIN NOVA');ui.wrapped('Версия '..APP_VERSION,ui.accent());ui.label('Разработчик: Air Brake')
    imgui.EndGroup();imgui.Spacing()
    ui.wrapped('Команды, организации и повседневные инструменты для Flin RP.',ui.muted)
    ui.endcard();imgui.Spacing()
    ui.label('ССЫЛКИ ПРОЕКТА')
    local telegram=uiFonts.brands and '\239\139\134' or (fa.ICON_FA_PAPER_PLANE or '')
    local youtube=uiFonts.brands and '\239\133\167' or (fa.ICON_FA_PLAY_CIRCLE or '')
    local available=imgui.GetContentRegionAvail().x
    local w=math.min(178,(available-12)/2)
    if ui.m3.button(telegram..'  Telegram##nova_tg',imgui.ImVec2(w,35)) then ui.openUrl('https://t.me/flin_nova') end
    imgui.SameLine()
    if ui.m3.button(youtube..'  YouTube##nova_yt',imgui.ImVec2(w,35)) then ui.openUrl('https://www.youtube.com/@air_brake') end
    imgui.Spacing();ui.small('Новости и обновления — в Telegram. Видео Air Brake — на YouTube.')
end

function ui.accent(a) return imgui.ImVec4(accent[0],accent[1],accent[2],a or 1) end
function ui.label(text) imgui.PushStyleColor(imgui.Col.Text,ui.muted);imgui.TextUnformatted(text or '');imgui.PopStyleColor() end
function ui.wrapped(text,color)
    if color then imgui.PushStyleColor(imgui.Col.Text,color) end
    imgui.PushTextWrapPos(0)
    imgui.TextUnformatted(text or '')
    imgui.PopTextWrapPos()
    if color then imgui.PopStyleColor() end
end
function ui.heading(text)
    if uiFonts.heading then imgui.PushFont(uiFonts.heading) end
    imgui.TextUnformatted(text or '')
    if uiFonts.heading then imgui.PopFont() end
end
function ui.title(text)
    if uiFonts.title then imgui.PushFont(uiFonts.title) end
    imgui.TextUnformatted(text or '')
    if uiFonts.title then imgui.PopFont() end
end
function ui.field(label,callback)
    ui.label(label); imgui.SetNextItemWidth(-1); callback()
end
function ui.primary(label,width,height)
    imgui.PushStyleColor(imgui.Col.Button,ui.accent(.74))
    imgui.PushStyleColor(imgui.Col.ButtonHovered,ui.accent(.95))
    local clicked=ui.m3.button(label,imgui.ImVec2(width or -1,height or 34))
    imgui.PopStyleColor(2)
    return clicked
end
function ui.card(id,width,height,title,description)
    imgui.BeginChild(id,imgui.ImVec2(width or 0,height),true)
    if title then ui.heading(title) end
    if description then ui.wrapped(description,ui.muted) end
end
function ui.endcard() imgui.EndChild() end
function ui.columns(minWidth,maxCols)
    local avail=imgui.GetContentRegionAvail().x
    local count=math.max(1,math.min(maxCols or 2,math.floor((avail+12)/(minWidth+12))))
    return count,(avail-12*(count-1))/count
end
function ui.duration(seconds)
    seconds=math.max(0,math.floor(seconds))
    if seconds>=3600 then return string.format('%d:%02d:%02d',math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60) end
    return string.format('%02d:%02d',math.floor(seconds/60),seconds%60)
end
function ui.key(key)
    if not key or key==0 then return 'Не назначена' end
    return vkeys.id_to_name(key) or tostring(key)
end
function ui.favoriteCount()
    local n=0
    for i in ipairs(commands) do if cfg.favorites['c'..i] then n=n+1 end end
    return n
end
function ui.doneCount()
    local n=0; for i=1,6 do if dailyChecks[i][0] then n=n+1 end end; return n
end
function ui.navigation(id,title,icon)
    local pos=imgui.GetCursorScreenPos()
    local width=imgui.GetContentRegionAvail().x
    local click=imgui.InvisibleButton('##navigate'..id,imgui.ImVec2(width,39))
    local hovered=imgui.IsItemHovered()
    local selectedTab=activeTab[0]==id
    local goal=selectedTab and 1 or (hovered and .46 or 0)
    local previous=ui.navFade[id] or goal
    local fade=previous+(goal-previous)*math.min(1,imgui.GetIO().DeltaTime*15)
    ui.navFade[id]=fade
    local draw=imgui.GetWindowDrawList()
    draw:AddRectFilled(pos,imgui.ImVec2(pos.x+width,pos.y+39),imgui.ColorConvertFloat4ToU32(ui.accent(fade*.16)),8)
    if selectedTab then draw:AddRectFilled(imgui.ImVec2(pos.x,pos.y+10),imgui.ImVec2(pos.x+3,pos.y+29),imgui.ColorConvertFloat4ToU32(ui.accent()),2) end
    local color=imgui.ColorConvertFloat4ToU32(selectedTab and ui.accent() or (hovered and ui.text or ui.muted))
    draw:AddText(imgui.ImVec2(pos.x+15,pos.y+11),color,icon or '')
    draw:AddText(imgui.ImVec2(pos.x+43,pos.y+10),color,title)
    if click then activeTab[0]=id; capture={kind='',index=0} end
end

function ui.catalog()
    imgui.SetNextItemWidth(-1)
    imgui.InputTextWithHint('##search', (fa.ICON_FA_SEARCH or '')..'  Найти команду, транспорт, телефон...',search,ffi.sizeof(search))
    local filterWidth=imgui.GetContentRegionAvail().x
    local rowUsed=0
    for i,label in ipairs(categories) do
        local width=imgui.CalcTextSize(label).x+24
        if rowUsed>0 and rowUsed+width+8<=filterWidth then imgui.SameLine(0,8) else rowUsed=0 end
        local pushed=selected[0]==i-1
        if pushed then imgui.PushStyleColor(imgui.Col.Button,ui.accent(.28)) end
        if ui.m3.button(label..'##filter'..i,imgui.ImVec2(width,30)) then selected[0]=i-1 end
        if pushed then imgui.PopStyleColor() end
        rowUsed=rowUsed+width+8
    end
    imgui.Checkbox('Только избранное##favoritefilter',favoritesOnly)
    local query=lowerUtf8(str(search))
    local matches={}
    for i,item in ipairs(commands) do
        local category=categories[item.c+1] or categories[2]
        if (selected[0]==0 or item.c==selected[0]) and (not favoritesOnly[0] or cfg.favorites['c'..i]) and
            (query=='' or lowerUtf8(item.n..' '..item.d..' '..category):find(query,1,true)) then matches[#matches+1]=i end
    end
    ui.label('Найдено: '..#matches..'  ·  Звезда закрепляет команду на главной')
    for _,i in ipairs(matches) do
        local item=commands[i]
        ui.card('catalog_row'..i,0,112)
        local available=imgui.GetContentRegionAvail().x
        imgui.BeginChild('catalog_text'..i,imgui.ImVec2(math.max(120,available-122),76),false,imgui.WindowFlags.NoScrollbar+imgui.WindowFlags.NoScrollWithMouse)
        ui.wrapped(item.n,ui.accent())
        ui.wrapped((categories[item.c+1] or 'Общие')..'  ·  '..item.d,ui.muted)
        imgui.EndChild(); imgui.SameLine()
        imgui.BeginGroup()
        local favorite=cfg.favorites['c'..i]==true
        if favorite then imgui.PushStyleColor(imgui.Col.Text,ui.accent()) end
        if ui.m3.button((fa.ICON_FA_STAR or '*')..(favorite and '  Убрать' or '  В избранное')..'##pin'..i,imgui.ImVec2(110,29)) then
            cfg.favorites['c'..i]=not favorite; saveConfig()
        end
        if favorite then imgui.PopStyleColor() end
        if ui.m3.button('В чат##prepare'..i,imgui.ImVec2(110,29)) then prepareChat(commandText(item)) end
        imgui.EndGroup(); ui.endcard()
    end
    if #matches==0 then
        ui.card('empty_catalog',0,112,'Ничего не найдено','Попробуй другое слово или сбрось фильтры.')
        if ui.m3.button('Сбросить поиск##resetsearch') then ffi.fill(search,ffi.sizeof(search)); selected[0]=0; favoritesOnly[0]=false end
        ui.endcard()
    end
end

function ui.binds()
    ui.wrapped('Одна команда или RP-строка на слот. Настройки каждого слота сохраняются отдельно.',ui.muted)
    local cols,width=ui.columns(275,2)
    for i=1,8 do
        if (i-1)%cols~=0 then imgui.SameLine() end
        ui.card('bind_card'..i,width,(capture.kind=='bind' and capture.index==i) and 490 or 452)
        ui.heading('Действие '..string.format('%02d',i))
        if imgui.Checkbox('Активно##enabled'..i,bindEnabled[i]) then cfg.binds['enabled'..i]=bindEnabled[i][0]; saveConfig() end
        ui.field('Название',function() imgui.InputText('##bindname'..i,bindTitles[i],ffi.sizeof(bindTitles[i])) end)
        ui.field('Команда или RP-строка',function() imgui.InputText('##bindcommand'..i,bindBuffers[i].command,ffi.sizeof(bindBuffers[i].command)) end)
        ui.field('Чат-команда без /',function() imgui.InputText('##bindalias'..i,bindBuffers[i].alias,ffi.sizeof(bindBuffers[i].alias)) end)
        if ui.m3.button((fa.ICON_FA_KEYBOARD or '')..'  '..ui.key(cfg.binds['key'..i])..'##bindkey'..i,imgui.ImVec2(-1,32)) then capture={kind='bind',index=i} end
        if capture.kind=='bind' and capture.index==i then ui.label('Нажми клавишу · Esc — отмена · Delete — сброс') end
        if ui.primary('Сохранить##bindsave'..i) then
            local old=cfg.binds['alias'..i]
            local alias=str(bindBuffers[i].alias):lower():gsub('[^%w_]','')
            local duplicate=false
            for other=1,8 do if other~=i and alias~='' and cfg.binds['alias'..other]==alias then duplicate=true end end
            if alias~='' and (duplicate or alias==cfg.main.open_cmd or alias=='rec' or alias=='flinrc' or alias=='ctime') then
                toast('Это имя уже занято другой командой')
            else
                if old and old~='' and old~=alias and type(sampUnregisterChatCommand)=='function' then pcall(sampUnregisterChatCommand,old) end
                cfg.binds['title'..i]=str(bindTitles[i]); cfg.binds['alias'..i]=alias
                cfg.binds['command'..i]=str(bindBuffers[i].command)
                saveConfig(); registerBindCommands(); toast('Действие сохранено')
            end
        end
        ui.endcard()
    end
end

function ui.reminders()
    ui.wrapped('Напоминания работают и при закрытом меню. Длительности задаёшь сам — под свои задачи.',ui.muted)
    local cols,width=ui.columns(275,2)
    for i,slot in ipairs(reminderSlots) do
        if (i-1)%cols~=0 then imgui.SameLine() end
        ui.card('reminder'..i,width,366)
        ui.heading((fa.ICON_FA_BELL or '')..'  Напоминание '..i)
        ui.field('Название',function()
            if imgui.InputText('##remindtitle'..i,slot.title,ffi.sizeof(slot.title)) then cfg.reminders['title'..i]=str(slot.title); saveConfig() end
        end)
        ui.field('Длительность в секундах',function()
            if imgui.InputInt('##remindduration'..i,slot.seconds) then cfg.reminders['seconds'..i]=math.max(1,math.min(86400,slot.seconds[0])); saveConfig() end
        end)
        if slot.running then
            ui.title(ui.duration(slot.ends-os.time()))
            imgui.ProgressBar(math.max(0,math.min(1,(slot.ends-os.time())/math.max(1,slot.total))),imgui.ImVec2(-1,4),'')
        else ui.label('Готово к запуску'); imgui.Dummy(imgui.ImVec2(0,19)) end
        local buttonWidth=(imgui.GetContentRegionAvail().x-12)/2
        if ui.primary((slot.running and 'Заново' or 'Запустить')..'##start'..i,buttonWidth) then startReminder(i) end
        imgui.SameLine()
        if ui.m3.button('Стоп##stoptimer'..i,imgui.ImVec2(buttonWidth,34)) then slot.running=false; if i==1 then timerRunning=false end end
        ui.endcard()
    end
    ui.card('calculator_options',0,186,'Калькулятор под чатом')
    if imgui.Checkbox('Ответ во время ввода примера',calcPreviewEnabled) then cfg.calc.preview=calcPreviewEnabled[0]; saveConfig() end
    ui.wrapped('Напиши 2+2 в поле чата: ответ появится ниже. Поддерживаются скобки, дроби и четыре основных действия.',ui.muted)
    ui.endcard()
end

function ui.appearance()
    local cols,width=ui.columns(145,3)
    ui.card('theme_presets',0,220+math.ceil(#palettes/cols)*52,'Твой акцент','Спокойный фон, чёткие границы и один цвет для важных действий.')
    cols,width=ui.columns(145,3)
    for i,palette in ipairs(palettes) do
        if (i-1)%cols~=0 then imgui.SameLine() end
        imgui.PushStyleColor(imgui.Col.Button,imgui.ImVec4(palette[2],palette[3],palette[4],.25))
        if ui.m3.button(palette[1]..'##palette'..i,imgui.ImVec2(width,32)) then usePalette(palette) end
        imgui.PopStyleColor()
    end
    ui.field('Свой цвет',function()
        if imgui.ColorEdit3('##customaccent',accent) then
            cfg.main.accent_r,cfg.main.accent_g,cfg.main.accent_b=accent[0],accent[1],accent[2]; saveConfig(); style()
        end
    end)
    ui.field('Непрозрачность окна',function() if imgui.SliderFloat('##windowalpha',alpha,.55,1,'%.2f') then cfg.main.alpha=alpha[0]; saveConfig(); style() end end)
    ui.endcard()
    ui.card('opening_settings',0,408,'Открытие и ввод')
    ui.field('Команда открытия без /',function() imgui.InputText('##opencmd',openCmdBuf,ffi.sizeof(openCmdBuf)) end)
    if ui.m3.button('Применить команду##applyopen',imgui.ImVec2(-1,33)) then
        local name=str(openCmdBuf):lower():gsub('[^%w_]','')
        local reserved=name=='rec' or name=='flinrc' or name=='ctime'
        for i=1,8 do if cfg.binds['alias'..i]==name then reserved=true end end
        if reserved then toast('Это имя уже используется') elseif setOpenCommand(name) then saveConfig(); toast('Команда открытия сохранена') else toast('Введи имя команды') end
    end
    if ui.m3.button((fa.ICON_FA_KEYBOARD or '')..'  Клавиша меню: '..ui.key(cfg.main.open_key)..'##openkey',imgui.ImVec2(-1,33)) then capture={kind='open',index=0} end
    if capture.kind=='open' then ui.label('Нажми клавишу · Esc — отмена') end
    if imgui.Checkbox('Исправлять раскладку в командах',ruLayoutEnabled) then cfg.main.ru_layout=ruLayoutEnabled[0]; saveConfig() end
    ui.wrapped('Если имя команды набрано русскими буквами, хелпер исправит его. Текст после команды сохраняется.',ui.muted)
    ui.endcard()
end

function ui.connection()
    ui.card('connection_status',0,87)
    ui.heading(sampGetGamestate()==3 and 'Соединение активно' or 'Ожидаем подключение')
    ui.label(net.busy and 'Выполняется переподключение...' or 'Ручное переподключение: /rec')
    ui.endcard()
    local cols,width=ui.columns(285,2)
    ui.card('autologin',width,458,'Автовход','Вход в аккаунт через форму Flin с задержкой 0,5 секунды.')
    if imgui.Checkbox('Включить автовход',loginEnabled) then cfg.login.enabled=loginEnabled[0]; saveConfig() end
    ui.field('Пароль аккаунта',function() imgui.InputText('##loginpassword',loginPassBuf,ffi.sizeof(loginPassBuf),imgui.InputTextFlags.Password) end)
    ui.field('Слово в форме входа',function() imgui.InputText('##loginkeyword',loginKeyBuf,ffi.sizeof(loginKeyBuf)) end)
    if ui.primary('Сохранить автовход') then cfg.login.password=str(loginPassBuf); cfg.login.keyword=str(loginKeyBuf); saveConfig(); toast('Настройки автовхода сохранены') end
    ui.wrapped('Пароль хранится локально открытым текстом в конфиге хелпера.',ui.muted)
    ui.endcard()
    if cols>1 then imgui.SameLine() end
    ui.card('autoreconnect',width,458,'Переподключение','Повторить подключение при потере связи с сервером.')
    if imgui.Checkbox('Автоматический реконнект',reconnectEnabled) then cfg.network.reconnect=reconnectEnabled[0]; saveConfig() end
    ui.field('Задержка, секунды',function() if imgui.SliderInt('##recdelay',reconnectDelay,1,60) then cfg.network.delay=reconnectDelay[0]; saveConfig() end end)
    ui.field('Количество попыток',function() if imgui.SliderInt('##recattempts',reconnectMax,1,20) then cfg.network.max_attempts=reconnectMax[0]; saveConfig() end end)
    if ui.primary('Переподключиться сейчас') then reconnectNow() end
    ui.wrapped('Команды: /rec и /flinrc.',ui.muted)
    ui.endcard()
end

function ui.clock()
    ui.card('clock_display',0,184,'CTime поверх игры','Чистая надпись без подложки. Положение и формат сохраняются.')
    if imgui.Checkbox('Показывать часы',ctimeEnabled) then
        cfg.ctime.enabled=ctimeEnabled[0]; if not ctimeEnabled[0] then ctimeMoveMode=false end; saveConfig()
    end
    ui.title(os.date(ctimeFormat[0]==1 and '%H:%M' or '%H:%M:%S')..(ctimeFormat[0]==3 and '.000' or ''))
    ui.endcard()
    local cols,width=ui.columns(285,2)
    ui.card('clock_type',width,430,'Шрифт и формат')
    ui.field('Гарнитура',function()
        local preview=ctimeFontNames[ctimeFontIndex[0]] or ctimeFontNames[1]
        if imgui.BeginCombo('##ctimefont',preview) then
            for i,name in ipairs(ctimeFontNames) do
                if imgui.Selectable(name..'##font'..i,ctimeFontIndex[0]==i) then ctimeFontIndex[0]=i; cfg.ctime.font_index=i; saveConfig() end
            end
            imgui.EndCombo()
        end
    end)
    local formats={'Часы и минуты','Часы, минуты и секунды','С миллисекундами'}
    ui.field('Формат времени',function()
        if imgui.BeginCombo('##ctimeformat',formats[ctimeFormat[0]] or formats[3]) then
            for i,name in ipairs(formats) do if imgui.Selectable(name..'##format'..i,ctimeFormat[0]==i) then ctimeFormat[0]=i; cfg.ctime.format=i; saveConfig() end end
            imgui.EndCombo()
        end
    end)
    ui.field('Размер',function() if imgui.SliderInt('##ctimesize',ctimeFontSize,10,32) then cfg.ctime.font_size=ctimeFontSize[0]; saveConfig() end end)
    local loaded=0; for _,package in ipairs(ctimeFontPackages) do if ctimeFontLoaded[package.name] then loaded=loaded+1 end end
    ui.wrapped(string.format('Шрифтов подключено: %d из %d',loaded,#ctimeFontPackages),ui.muted)
    ui.endcard()
    if cols>1 then imgui.SameLine() end
    ui.card('clock_position',width,430,'Цвет и положение')
    ui.field('Основное время',function() if imgui.ColorEdit3('##ctimecolor',ctimeColor) then cfg.ctime.color_r,cfg.ctime.color_g,cfg.ctime.color_b=ctimeColor[0],ctimeColor[1],ctimeColor[2]; saveConfig() end end)
    ui.field('Миллисекунды',function() if imgui.ColorEdit3('##ctimemscolor',ctimeMsColor) then cfg.ctime.ms_r,cfg.ctime.ms_g,cfg.ctime.ms_b=ctimeMsColor[0],ctimeMsColor[1],ctimeMsColor[2]; saveConfig() end end)
    ui.label(string.format('X %d   ·   Y %d',tonumber(cfg.ctime.x) or 130,tonumber(cfg.ctime.y) or 727))
    if ui.primary('Переместить часы') then
        ctimeMoveOrigin={x=cfg.ctime.x,y=cfg.ctime.y}
        ctimeEnabled[0]=true; cfg.ctime.enabled=true; ctimeMoveMode=true; saveConfig(); open[0]=false
        toast('Часы следуют за курсором. ЛКМ — сохранить; Esc — отмена.')
    end
    if ui.m3.button('Сбросить положение##resetclock',imgui.ImVec2(-1,32)) then cfg.ctime.x,cfg.ctime.y=130,727; saveConfig() end
    ui.wrapped('Шрифты загружаются в moonloader/fonts/ctime. Быстрый доступ к настройкам: /ctime.',ui.muted)
    ui.endcard()
end

function ui.notebook()
    ui.card('daily_checklist',0,444,'Мой день', 'Шесть личных задач. Отметки сбрасываются с началом нового дня.')
    for i=1,6 do
        if imgui.Checkbox('##daily'..i,dailyChecks[i]) then cfg.daily['done'..i]=dailyChecks[i][0]; saveConfig() end
        imgui.SameLine(); imgui.SetNextItemWidth(-1)
        if imgui.InputText('##dailytitle'..i,dailyTitles[i],ffi.sizeof(dailyTitles[i])) then cfg.daily['title'..i]=str(dailyTitles[i]); saveConfig() end
    end
    imgui.ProgressBar(ui.doneCount()/6,imgui.ImVec2(-1,5),'')
    ui.label(string.format('%d из 6 выполнено сегодня',ui.doneCount())); ui.endcard()
    ui.card('local_notes',0,410,'Заметки','Цены, планы, нужные ID и любая информация для себя.')
    if imgui.InputTextMultiline('##notes',notes,ffi.sizeof(notes),imgui.ImVec2(-1,147)) then notesDirtyAt=os.clock(); notesSaved=false end
    ui.label(notesSaved and 'Сохранено на этом компьютере' or 'Сохраняется...')
    if ui.m3.button('Сохранить сейчас##savenotes',imgui.ImVec2(-1,32)) then if saveNotes() then toast('Заметки сохранены') end end
    ui.endcard()
end

function ui.players()ui.wheelSettings()end

-- Модули организаций. Списки взяты из справки сервера и снимков пользователя.
local org = {id=0,rank=0,rankName='',source='нет данных',updated=0,pending=0,busy=false,epoch=0}
cfg.organization=cfg.organization or {automatic=true,id=0,rank=0}
cfg.roleplay=cfg.roleplay or {enabled=false,delay=1400}
local orgAuto=new.bool(cfg.organization.automatic~=false)
local rpEnabled=new.bool(cfg.roleplay.enabled==true)
local rpDelay=new.int(tonumber(cfg.roleplay.delay) or 1400)
local orgRank=new.int(tonumber(cfg.organization.rank) or 0)
local orgSearch=new.char[128]()
local orgNames={[0]='Гражданский',[1]='Police [LS]',[2]='Police [SF]',[3]='Police [LV]',[4]='FBI',[5]='Национальная гвардия',[6]='Радиоцентр [LS]',[7]='Russian Mafia',[8]='La Cosa Nostra',[9]='Yakuza',[10]='The Grove Gang',[11]='The Ballas Gang',[12]='The Rifa Gang',[13]='The Aztecas Gang',[14]='The Vagos Gang',[15]='Больница [LS]',[16]='Больница [SF]',[17]='Больница [LV]',[18]='Радиоцентр [SF]',[19]='Правительство',[21]='Тюрьма',[22]='Автошкола',[23]='Bikers',[24]='Радиоцентр [LV]',[25]='Police [RC]'}
local orgTypes={[1]='police',[2]='police',[3]='police',[25]='police',[4]='fbi',[5]='army',[6]='news',[18]='news',[24]='news',[7]='mafia',[8]='mafia',[9]='mafia',[10]='gang',[11]='gang',[12]='gang',[13]='gang',[14]='gang',[15]='medic',[16]='medic',[17]='medic',[19]='government',[21]='prison',[22]='school',[23]='bikers'}
local factionSets={
 police='r rb d db ir irb leave members getgun givecopkey sellgunlic udo cuff uncuff convoy arrest unkpz su clear z cput wanted tazer ticket find frisk take ram dplant addtime break dbreak repaircam unmask panic strob siren myfstats fstats',
 fbi='r rb d db ir irb leave members getgun givecopkey sellgunlic udo cuff uncuff convoy arrest unkpz su clear cput wanted tazer ticket find frisk take ram dplant tipster spy addtime break repaircam panic demote strob siren myfstats fstats',
 army='r rb d db ir irb leave members getgun givearmykey sellskin udo posts warehouse myfstats fstats',
 news='r rb ir irb leave members udo rstats givenewskey news edit prognoz statsradio myfstats fstats',
 medic='r rb d db ir irb leave members heal givemedcard medins healaddict healdisease changesex reanimate myfstats fstats',
 government='r rb d db ir irb leave members getgun cuff uncuff convoy unarrest tazer givepassport selllawyerlic demote myfstats fstats',
 prison='r rb d db ir irb leave members getgun cuff uncuff convoy tazer giveprisonkey heal zlock myfstats frisk take addtime fstats',
 mafia='f fb leave members bizwar bizlist tie untie gag ungag cput rob makegun de ak47 m4 mp5 captstats statswar myfstats fstats',
 gang='f fb leave members capture gmap graffiti gonline geject cput makegun de ak47 m4 mp5 sellgun nload unload cdrugs ddrugs sdrugs gregpc topweek captstats statswar myfstats fstats'
}
local desc={cuff='Надеть наручники',uncuff='Снять наручники',convoy='Сопровождение',arrest='Арест',unkpz='Освободить из заключения',unarrest='Освободить из заключения',su='Объявить розыск',clear='Снять розыск',z='Начать погоню',cput='Посадить в транспорт',frisk='Обыск',take='Изъятие: выбор в диалоге',ticket='Выписать штраф',heal='Лечение',givemedcard='Выдать медкарту',medins='Медицинская страховка',healaddict='Лечение зависимости',healdisease='Лечение болезни',changesex='Смена пола',reanimate='Реанимация',givepassport='Выдать паспорт',selllawyerlic='Лицензия адвоката',givecopkey='Пропуск полиции',givearmykey='Пропуск армии',givenewskey='Пропуск СМИ',giveprisonkey='Пропуск тюрьмы',sellskin='Продать военную форму',sellgunlic='Лицензия на оружие',udo='Удостоверение',getgun='Оружие со склада',members='Состав организации',leave='Выход из организации',myfstats='Статистика организации',fstats='Статистика сотрудника (ранг 9)',rstats='Статистика сотрудника',posts='Меню постов',warehouse='Контракты',news='Панель радиостанции',edit='Редактирование объявлений',prognoz='Прогноз погоды и эфир',statsradio='Статистика радио',tipster='Управление жучками',spy='Маскировка',demote='Разжалование',addtime='Добавить срок',zlock='Дверь камеры',tie='Связать',untie='Развязать',gag='Кляп',ungag='Снять кляп',rob='Ограбление',makegun='Сборка оружия',bizwar='Захват бизнеса',bizlist='Список бизнесов',capture='Захват территории',gmap='Территории',graffiti='Граффити',gonline='Онлайн банд',geject='Высадить противника',sellgun='Продажа оружия',nload='Загрузить наркотики',unload='Разгрузить наркотики',cdrugs='Посадить семена',ddrugs='Собрать растение',sdrugs='Найти растение',gregpc='Регистрация ПК',topweek='Недельный топ',captstats='Лучшие участники захватов',statswar='Статистика захватов',wanted='Розыск',tazer='Тайзер',find='Поиск игрока',ram='Вскрытие двери',dplant='Удаление растения',repaircam='Ремонт камеры',panic='Запрос подкрепления',unmask='Снять маску',strob='Стробоскоп',siren='Мигалка', ['break']='Препятствие',dbreak='Убрать препятствие'}
local syntax={}
for _,k in ipairs({'cuff','uncuff','convoy','arrest','unkpz','su','clear','z','cput','find','frisk','givecopkey','sellgunlic','givearmykey'}) do syntax[k]=' [id игрока]' end
syntax.addtime=' [id игрока] [время]'; syntax.sellskin=' [id игрока] [стоимость]';syntax.ticket=' [ID/имя] [1–5000] [причина]';syntax.fstats=' ID'
-- Отыгровки описывают действие персонажа, а не название команды.
local rpDefaults={
 r='/me поднёс рацию ко рту и зажал кнопку передачи',
 d='/me переключил рацию на волну департамента и зажал кнопку передачи',
 ir='/me настроил рацию на межведомственную волну и начал передачу',
 f='/me включил портативную рацию, поднёс её ко рту и зажал кнопку передачи',
 rb='',db='',irb='',fb='',
 leave='/me написал заявление об уходе и поставил подпись внизу документа',
 members='/me достал телефон и открыл список участников своей организации',
 getgun='/me сверил ведомость выдачи снаряжения и расписался за получение оружия',
 givecopkey='/me достал служебный пропуск и сверил данные в журнале доступа',
 givearmykey='/me открыл журнал контрольно-пропускного пункта и проверил данные пропуска',
 givenewskey='/me сверил данные сотрудника с реестром пропусков радиоцентра',
 giveprisonkey='/me проверил полномочия сотрудника в журнале доступа исправительного учреждения',
 sellgunlic='/me сверил документы гражданина и заполнил бланк лицензии на оружие',
 sellskin='/me достал комплект военной формы и подготовил накладную на его выдачу',
 udo='/me достал удостоверение из кармана, раскрыл его и показал фотографию с личными данными',
 cuff='/me достал наручники, завёл руки задержанного за спину и защёлкнул браслеты на запястьях',
 uncuff='/me достал ключ от наручников и поочерёдно открыл замки браслетов',
 convoy='/me встал сбоку от сопровождаемого и взял его под локоть, контролируя движение',
 arrest='/me сверил материалы задержания и заполнил протокол передачи задержанного под стражу',
 unkpz='/me проверил основание освобождения и оформил запись в журнале учёта задержанных',
 unarrest='/me сверил документы по делу и подготовил распоряжение об освобождении',
 su='/me открыл служебную базу и внёс данные разыскиваемого в ориентировку',
 clear='/me проверил материалы дела и внёс постановление о прекращении розыска в базу',
 z='/me включил служебную рацию и сообщил диспетчеру приметы преследуемого',
 cput='/me открыл дверь транспорта и, придерживая сопровождаемого, усадил его на сиденье',
 wanted='/me открыл на служебном устройстве список действующих ориентировок',
 tazer='/me извлёк электрошокер из кобуры и снял его с предохранителя',
 ticket='/me достал бланк постановления и внёс в него сведения о нарушении и сумме штрафа',
 find='/me сверил данные разыскиваемого с информацией на служебном устройстве',
 frisk='/me надел перчатки и последовательно осмотрел карманы и личные вещи гражданина',
 take='/me подготовил бланк описи и пакет для хранения изымаемых предметов',
 ram='/me проверил крепление инструмента для вскрытия и приготовился воздействовать на дверной замок',
 dplant='/me надел перчатки, извлёк растение из грунта и поместил его в пакет для вещественных доказательств',
 tipster='/me проверил заряд и соединение переносного оборудования для работы с передатчиками',
 spy='/me достал подготовленный комплект одежды и проверил детали своего прикрытия',
 addtime='/me открыл личное дело заключённого и оформил запись о дополнительном сроке',
 ['break']='/me достал ограждение из служебного транспорта и подготовил место для его установки',
 dbreak='/me проверил обстановку и подготовился убрать служебное ограждение',
 repaircam='/me отключил питание камеры, открыл защитный кожух и проверил соединения проводов',
 unmask='/me взялся за край маски и осторожно снял её с лица гражданина',
 panic='/me нажал кнопку экстренного вызова на служебной рации и передал координаты',
 strob='/me протянул руку к панели управления и переключил тумблер стробоскопа',
 siren='/me проверил крепление сигнального маяка и подключил его питание',
 demote='/me сверил материалы служебного дела и подписал приказ об изменении должности',
 myfstats='/me открыл на телефоне сводку работы своей организации',
 fstats='/me открыл карточку сотрудника и просмотрел сведения о выполненной работе',
 rstats='/me открыл рабочую карточку сотрудника радиоцентра',
 posts='/me развернул схему охраняемых объектов и сверил расположение постов',
 warehouse='/me открыл реестр поставок и проверил сведения о действующих контрактах',
 heal='/me обработал руки антисептиком, надел перчатки и подготовил необходимые перевязочные материалы',
 givemedcard='/me сверил результаты осмотра и внёс данные пациента в медицинскую карту',
 medins='/me проверил документы пациента и заполнил бланк медицинского страхования',
 healaddict='/me проверил назначения врача и подготовил стерильные принадлежности для процедуры',
 healdisease='/me выслушал жалобы пациента, сверил анамнез и подготовил план лечения',
 changesex='/me проверил информированное согласие пациента и подготовил медицинскую документацию',
 reanimate='/me проверил дыхание и пульс пострадавшего, затем подготовил реанимационное оборудование',
 zlock='/me достал служебный ключ и вставил его в замок двери камеры',
 givepassport='/me сверил личные данные гражданина и заполнил бланк паспорта',
 selllawyerlic='/me проверил документы гражданина и подготовил бланк лицензии на юридическую практику',
 news='/me занял место у пульта радиоцентра и проверил состояние студийного оборудования',
 edit='/me открыл редактор объявлений и проверил текст на ошибки и соответствие правилам публикации',
 prognoz='/me сверил актуальную метеосводку и подготовил текст прогноза для эфира',
 statsradio='/me открыл журнал эфиров и просмотрел отчёт о работе радиоцентра',
 bizwar='/me развернул карту района и обозначил участникам точку сбора у бизнеса',
 bizlist='/me открыл записную книжку и просмотрел список подконтрольных заведений',
 tie='/me достал верёвку, завёл руки человека за спину и затянул удерживающий узел',
 untie='/me ослабил удерживающий узел и снял верёвку с запястий',
 gag='/me достал ткань и закрепил её в качестве кляпа',
 ungag='/me ослабил крепление ткани и осторожно убрал кляп',
 rob='/me осмотрел карманы и сумку человека, отбирая ценные вещи',
 makegun='/me разложил детали на рабочей поверхности и приступил к сборке оружия',
 de='/me соединил основные узлы пистолета и проверил работу затвора',
 ak47='/me установил затворную группу и закрепил крышку ствольной коробки автомата',
 m4='/me соединил верхнюю и нижнюю части ствольной коробки винтовки и проверил крепления',
 mp5='/me собрал основные узлы пистолета-пулемёта и проверил работу механизма',
 captstats='/me открыл записи группы и просмотрел результаты участников столкновений',
 statswar='/me сверил последние записи о противостоянии за территорию',
 capture='/me развернул карту квартала и указал участникам группы направление выдвижения',
 gmap='/me достал карту района и осмотрел отмеченные границы территорий',
 graffiti='/me сверил отметки в записной книжке с расположением рисунков на стенах',
 gonline='/me включил портативную рацию и проверил присутствие участников на связи',
 geject='/me распахнул дверь автомобиля и ухватился за одежду сидящего внутри человека',
 sellgun='/me проверил состояние оружия и подготовил его к передаче покупателю',
 nload='/me поднял упакованный груз и подготовил свободное место для погрузки',
 unload='/me открыл грузовой отсек и подготовился перенести упакованный груз',
 cdrugs='/me разрыхлил грунт, поместил семена в лунку и присыпал их землёй',
 ddrugs='/me осмотрел растение и аккуратно собрал созревшие части в пакет',
 sdrugs='/me осмотрел участок и сверил ориентиры с отметками в записной книжке',
 gregpc='/me открыл список участников группы и внёс сведения для регистрации',
 topweek='/me просмотрел записи о результатах группы за последнюю неделю'
}
local function rpText(cmd)
 local custom=cfg.roleplay['text_'..cmd]
 if custom and not custom:find('подготовился выполнить',1,true) then return (custom:gsub('\\n','\n')) end
 return rpDefaults[cmd] or ''
end
for cmd,value in pairs(cfg.roleplay) do
 if type(value)=='string' and value:find('подготовился выполнить',1,true) then cfg.roleplay[cmd]=nil end
end
desc.r='Рация организации';desc.rb='Внеигровая рация';desc.d='Волна департамента';desc.db='Внеигровой департамент';desc.ir='Межведомственная рация';desc.irb='Внеигровая межведомственная рация';desc.f='Связь организации';desc.fb='Внеигровая связь'

local rpBypass=false
local leadership={}
do
-- Справочник руководства из серверного окна «Команды лидеров и заместителей».
local leadershipCommands='rang invite uninvite ofuninvite lmenu storage fcs fdoor fwarn funwarn blacklist fcars setvacancy'
local function isLeadershipCommand(cmd) return (' '..leadershipCommands..' '):find(' '..cmd..' ',1,true)~=nil end
local function factionCommandList()
 local base=factionSets[orgTypes[org.id]] or ''
 if org.id~=0 and org.rank>=9 then return base..' '..leadershipCommands end
 return base
end
local leaderDescriptions={rang='Изменение ранга',invite='Приём в организацию',uninvite='Увольнение',ofuninvite='Увольнение офлайн',lmenu='Панель руководства',storage='Доступ к складу',fcs='Доступ к складу одежды',fdoor='Двери организации',fwarn='Выдать предупреждение',funwarn='Снять предупреждение',blacklist='Чёрный список',fcars='Транспорт организации',setvacancy='Управление вакансиями'}
for cmd,title in pairs(leaderDescriptions) do desc[cmd]=title end
rpDefaults.rang='/me открыл личное дело сотрудника и сверил сведения о его работе\n/do В деле находятся документы о текущей должности и результатах службы.\n/me подготовил приказ об изменении должности и поставил подпись'
rpDefaults.invite='/me проверил документы кандидата и заполнил бланк приёма\n/do Данные кандидата внесены в кадровую карточку.\n/me подготовил карточку для регистрации в организации'
rpDefaults.uninvite='/me открыл личное дело сотрудника и подготовил приказ об увольнении\n/do На бланке указаны данные сотрудника и основание кадрового решения.\n/me подписал приказ и передал его для регистрации'
rpDefaults.ofuninvite='/me нашёл личное дело сотрудника в кадровом реестре\n/do Документы сотрудника доступны для заочного оформления приказа.\n/me подготовил и подписал приказ об увольнении'
rpDefaults.lmenu='/me включил служебный планшет и открыл панель руководителя\n/do На экране отображаются разделы управления организацией.'
rpDefaults.storage='/me достал связку служебных ключей и подошёл к замку склада\n/do На связке находится ключ от складского помещения.\n/me вставил ключ в замок и повернул его'
rpDefaults.fcs='/me проверил журнал доступа к складу одежды и достал ключ\n/do Ключ от помещения находится в руке.\n/me изменил положение замка на двери склада одежды'
rpDefaults.fdoor='/me достал служебный ключ и вставил его в замок двери\n/do Ключ подходит к замку двери организации.\n/me повернул ключ, изменив положение запирающего механизма'
rpDefaults.fwarn='/me сверил материалы служебной проверки и заполнил бланк предупреждения\n/do В бланке указаны сведения о сотруднике и основании взыскания.\n/me подписал документ и подготовил запись в личное дело'
rpDefaults.funwarn='/me проверил основания пересмотра взыскания и открыл личное дело сотрудника\n/do Документы о предупреждении находятся в личном деле.\n/me подготовил распоряжение о снятии предупреждения'
rpDefaults.blacklist='/me открыл реестр ограничений и сверил данные гражданина\n/do На экране отображаются записи чёрного списка организации.'
rpDefaults.fcars='/me открыл журнал автопарка и сверил сведения о служебном транспорте\n/do В журнале указаны закреплённые автомобили и ответственные сотрудники.'
rpDefaults.setvacancy='/me сверил штатное расписание и открыл список свободных должностей\n/do На столе находится актуальный перечень вакансий.\n/me подготовил изменения в объявлении о наборе'
local criminalLeaderRp={
 rang='/me просмотрел записи о делах участника и обсудил с ним новое положение в группе\n/do Записная книжка с распределением обязанностей раскрыта.\n/me внёс изменения в распределение обязанностей',
 invite='/me переговорил с кандидатом и сверил рекомендации участников группы\n/do Записная книжка со списком участников находится в руке.\n/me подготовил запись о новом участнике',
 uninvite='/me сверил записи о делах участника и сообщил ему решение руководства\n/do Записная книжка со списком участников раскрыта.\n/me подготовился исключить участника из списка группы',
 ofuninvite='/me открыл записи об участнике и подготовил сообщение доверенным людям\n/do Решение об исключении записано в блокноте.',
 fwarn='/me сверил обстоятельства проступка и сообщил участнику о предупреждении\n/do Сведения о проступке записаны в блокноте руководства.',
 funwarn='/me пересмотрел записи о проступке и подготовил отметку о снятии предупреждения\n/do Блокнот с распределением обязанностей находится в руке.',
 setvacancy='/me просмотрел список участников и подготовил сообщение о поиске новых людей\n/do В записной книжке отмечены свободные обязанности.'
}
local ordinaryRpText=rpText
rpText=function(cmd)
 local kind=orgTypes[org.id]
 if not cfg.roleplay['text_'..cmd] and (kind=='mafia' or kind=='gang' or kind=='bikers') and criminalLeaderRp[cmd] then return criminalLeaderRp[cmd] end
 return ordinaryRpText(cmd)
end
-- Развёрнутые отыгровки там, где действие состоит из нескольких шагов.
rpDefaults.cuff='/me достал наручники из крепления на поясе\n/do Браслеты наручников раскрыты и готовы к использованию.\n/me подвёл браслеты к запястьям задержанного'
rpDefaults.uncuff='/me достал ключ от наручников и проверил положение замков\n/do Ключ находится между пальцами.\n/me вставил ключ в замки и поочерёдно открыл браслеты'
rpDefaults.frisk='/me надел перчатки и попросил гражданина сохранять неподвижность\n/do Перчатки надеты, пакет для описи подготовлен.\n/me последовательно осмотрел карманы и личные вещи гражданина'
rpDefaults.heal='/me обработал руки антисептиком и раскрыл медицинскую сумку\n/do В сумке находятся стерильные перевязочные материалы.\n/me надел перчатки и подготовил необходимые принадлежности для оказания помощи'
rpDefaults.givemedcard='/me сверил личные данные пациента и результаты медицинского осмотра\n/do Бланк медицинской карты подготовлен для заполнения.\n/me внёс результаты осмотра и подписал медицинскую карту'
rpDefaults.reanimate='/me проверил дыхание и пульс пострадавшего\n/do Реанимационное оборудование подготовлено рядом с пострадавшим.\n/me надел перчатки и подготовился к проведению реанимационных мероприятий'
rpDefaults.arrest='/me сверил материалы задержания и проверил данные задержанного\n/do Бланк протокола передачи под стражу находится в руках.\n/me заполнил протокол и подготовил документы для регистрации'
rpDefaults.take='/me надел перчатки и раскрыл бланк описи\n/do Рядом подготовлен пакет для хранения изымаемых предметов.\n/me подготовился внести сведения об изымаемых предметах в опись'
rpDefaults.pass='/me достал паспорт, раскрыл его и повернул страницей с фотографией к человеку'
rpDefaults.medcard='/me достал медицинскую карту и показал страницу с результатами осмотра'
rpDefaults.license='/me достал документы и показал действующие лицензии'
rpDefaults.carpass='/me достал документы на транспорт и показал страницу с регистрационными данными'
rpDefaults.pay='/me достал деньги и отсчитал сумму для передачи'
local civilianRpCommands={pay=true,pass=true,medcard=true,license=true,carpass=true}
local function playRoleplayCommand(text,force,validate)
 local cmd=(text or ''):match('^/(%w+)')
 if not cmd then return false end
 local allowed=(' '..factionCommandList()..' '):find(' '..cmd..' ',1,true)
 if not allowed and not (force and civilianRpCommands[cmd]) then return false end
 if not force and not rpEnabled[0] then return false end
 if org.busy then message('Дождись окончания отыгровки или отмени её в разделе организации.');return true end
 if syntax[cmd] and not text:find('%s+%S') then return false end
 if (cmd=='rang' or cmd=='invite' or cmd=='uninvite' or cmd=='ofuninvite' or cmd=='fwarn' or cmd=='funwarn') and not text:find('%s+%S') then return false end
 if (cmd=='r' or cmd=='d' or cmd=='ir' or cmd=='f') and not text:find('%s+%S') then return false end
 local lines=rpText(cmd)
 local kind=orgTypes[org.id]
 if not cfg.roleplay['text_'..cmd] and (kind=='mafia' or kind=='gang' or kind=='bikers') then lines=criminalLeaderRp[cmd] or lines end
 if lines=='' then return false end
 org.busy=true;local epoch=org.epoch
 suite.spawn(function()
  for line in lines:gmatch('[^\r\n]+') do
   if org.epoch~=epoch or sampGetGamestate()~=3 or (validate and not validate()) then org.busy=false;return end
   if line:match('^/me ') or line:match('^/do ') or line:match('^/todo ') then
    rpBypass=true;sampSendChat(cp1251:decode(line));rpBypass=false
    wait(math.max(1000,rpDelay[0]))
   end
  end
  if org.epoch==epoch and sampGetGamestate()==3 and (not validate or validate()) then rpBypass=true;sampSendChat(text);rpBypass=false;suite.commandSent(text,'РП') end
  org.busy=false
 end, 'roleplay')
 return true
end

leadership.commands=leadershipCommands;leadership.play=playRoleplayCommand
end
local rpBuffers={}
-- Сервер обновляет только организацию. Ранг всегда выбирает пользователь.
local function orgSave()
 cfg.organization.id=org.id;cfg.organization.rank=org.rank
 cfg.organization['manual_rank_'..org.id]=org.rank;cfg.organization.manual_rank=true;saveConfig()
end
local function setOrg(id,rank,source)
 id=tonumber(id) or 0;if not orgNames[id] then return false end
 local manual=cfg.organization['manual_rank_'..id]
 if source=='ручной выбор' then manual=tonumber(rank)
 elseif manual==nil and id==tonumber(cfg.organization.id) then manual=tonumber(cfg.organization.rank) end
 manual=id==0 and 0 or math.max(0,math.min(10,math.floor(tonumber(manual) or 0)))
 local changed=org.id~=id
 if changed or manual~=org.rank then org.epoch=org.epoch+1;org.busy=false end
 if changed then org.onDuty=nil;org.dutyModel=nil;if activeTab[0]==9 then activeTab[0]=0 end end
 org.id=id;org.rank=manual;orgRank[0]=manual;org.rankName='';org.source=source;org.updated=os.time()
 if suite then suite.indexDirty=true end
 orgSave();return true
end
setOrg(cfg.organization.id,cfg.organization.rank,'сохранено')

local function orgNameId(value)
 if type(value)=='table' then value=value.id or value.name or value.title end
 if type(value)=='number' then return orgNames[value] and value or nil end
 if type(value)~='string' then return nil end
 local number=tonumber(value);if number and orgNames[number] then return number end
 local t=lowerUtf8(utf8FromGame(value)):gsub('{%x%x%x%x%x%x}',''):gsub('%s+',' ')
 if t:find('гражданск',1,true) or t:find('не состоит',1,true) or t:find('отсутствует',1,true) or t=='нет' or t=='none' then return 0 end
 for id,name in pairs(orgNames) do if t:find(lowerUtf8(name),1,true) then return id end end
 local aliases={lspd=1,sfpd=2,lvpd=3,rcsd=25,fbi=4,lsmc=15,sfmc=16,lvmc=17}
 for alias,id in pairs(aliases) do if t==alias then return id end end
 if t:find('национальн',1,true) or t:find('армия',1,true) then return 5 end
 if t:find('правительств',1,true) or t:find('мэрия',1,true) then return 19 end
 if t:find('тюрьма',1,true) or t:find('фсин',1,true) then return 21 end
 if t:find('автошкол',1,true) or t:find('лицензер',1,true) then return 22 end
 return nil
end
local function orgParse(text)
 text=utf8FromGame(text or ''):gsub('{%x%x%x%x%x%x}','')
 local orgLine,needOrg
 for line in text:gmatch('[^\r\n]+') do
  local lower=lowerUtf8(line)
  if needOrg and not orgLine and line:find('%S') then orgLine=line;needOrg=false end
  if lower:find('организац',1,true) or lower:find('фракци',1,true) then
   local v=line:match('[:\t]%s*(.+)');if v then orgLine=v else needOrg=true end
  end
 end
 if not orgLine then return false end
 local id=orgNameId(orgLine);if id==nil then return false end
 setOrg(id,nil,'статистика CEF');org.pending=0;org.stage='';return true
end
local function orgJson(data,depth)
 if type(data)~='table' or (depth or 0)>3 then return false end
 -- Не принимаем статистику другого игрока за собственную.
 local nickname=data.nickname or data.nick
 if nickname and type(nickname)=='string' then
  local ok,selfId=sampGetPlayerIdByCharHandle(PLAYER_PED)
  if ok and lowerUtf8(utf8FromGame(nickname))~=lowerUtf8(utf8FromGame(sampGetPlayerNickname(selfId))) then return false end
 end
 local value=data.organization or data.faction or data.fraction or data.org or data.organizationId or data.factionId or data.fractionId or data.faction_id or data.fraction_id or data.org_id or data.factionName or data.fractionName
 local id=orgNameId(value)
 if id~=nil then
  setOrg(id,nil,'данные CEF')
  local duty=data.onDuty;if duty==nil then duty=data.on_duty end;if duty==nil then duty=data.inUniform end;if duty==nil then duty=data.in_uniform end
  if type(duty)=='boolean' or duty==0 or duty==1 then org.onDuty=duty==true or duty==1;if doesCharExist(PLAYER_PED) then org.dutyModel=getCharModel(PLAYER_PED) end end
  org.rankName='';org.pending=0;org.stage='';return true
 end
 for _,key in ipairs({'data','stats','statistics','character','profile','player'}) do
  if orgJson(data[key],(depth or 0)+1) then return true end
 end
 if type(data[1])=='string' and type(data[2])=='table' and data[1]:lower():find('stat',1,true) then return orgJson(data[2],(depth or 0)+1) end
 return false
end
-- Статистика FlinUI Nov 23 2026: пакет 251/0x6B. Окно и агрегатор
-- захвата ввода используют один show-флаг. Меняется только его присваивание
-- при служебном запросе; файл ASI, обработчики ввода и остальные окна не меняются.
org.guard={active=false}
pcall(ffi.cdef,[[void* __stdcall GetModuleHandleA(const char*);void* __stdcall GetCurrentProcess(void);int __stdcall FlushInstructionCache(void*,const void*,size_t);]])
function org.guard.module()
 local ok,address=pcall(function()return tonumber(ffi.cast('uintptr_t',ffi.C.GetModuleHandleA('FlinUI.asi')))end)
 return ok and address and address>0x10000 and address or nil
end
function org.guard.valid(base,allowHidden)
 if not base or org.guard.module()~=base then return false end
 local ok,result=pcall(function()
  if memory.getuint16(base)~=0x5A4D then return false end
  local offset=memory.getuint32(base+0x3C);if offset<0x40 or offset>0x1000 then return false end;local pe=base+offset
  if memory.getuint32(pe)~=0x4550 or memory.getuint16(pe+4)~=0x14C then return false end
  -- Все адреса ниже дополнительно сверяются по инструкциям и абсолютному RVA.
  if memory.getuint32(pe+8)~=1795423753 or memory.getuint32(pe+24+56)~=9994240 then return false end
  local flag=base+0x834FC1;local setter=base+0x197CBA;local input=base+0x1B409E
  if memory.getuint8(setter)~=0xC6 or memory.getuint8(setter+1)~=5 or memory.getuint32(setter+2)~=flag then return false end
  local value=memory.getuint8(setter+6)
  if value~=1 and not(allowHidden and value==0)then return false end
  if memory.getuint8(input)~=0x0F or memory.getuint8(input+1)~=0xB6 or memory.getuint8(input+2)~=5 or memory.getuint32(input+3)~=flag then return false end
  if memory.getuint8(input+7)~=0x84 or memory.getuint8(input+8)~=0xC0 then return false end
  local parser=base+0x197A40
  if memory.getuint8(parser)~=0x55 or memory.getuint8(parser+1)~=0x89 or memory.getuint8(parser+2)~=0xE5 then return false end
  return true
 end)
 return ok and result
end
function org.guard.write(base,value)
 memory.setuint8(base+0x197CC0,value,true)
 pcall(function()ffi.C.FlushInstructionCache(ffi.C.GetCurrentProcess(),ffi.cast('const void*',base+0x197CC0),1)end)
 return memory.getuint8(base+0x197CC0)==value
end
function org.guard.begin()
 local g=org.guard;if g.active then return false,'Проверка уже выполняется.'end
 local base=g.module()
 if not g.valid(base,false)then return false,'Эта сборка FlinUI не прошла проверку сигнатур. Запрос не отправлен, чтобы не открыть CEF.'end
 if memory.getuint8(base+0x834FC1)~=0 then return false,'Статистика уже открыта. Закрой её перед скрытым запросом.'end
 g.base=base;g.oldStamp=memory.getuint32(base+0x834FBC);g.active=true;g.deadline=os.clock()+7;g.releaseAt=nil
 local ok,result=pcall(g.write,base,0)
 if not ok or not result then g.stop();return false,'Не удалось включить скрытый сбор статистики.'end
 return true
end
function org.guard.stop()
 local g=org.guard
 if g.active and g.valid(g.base,true)then pcall(g.write,g.base,1)end
 g.active=false;g.releaseAt=nil
end
function org.guard.complete()
 -- Держим запрет до конца сетевого обработчика и ещё нескольких кадров:
 -- FlinUI может обработать тот же пакет после callback MoonLoader.
 if org.guard.active then org.guard.releaseAt=os.clock()+.20 end
end
function org.guard.cacheText(base)
 local groups=memory.getuint32(base+0x8350A8);if groups>8 then return end
 local lines={}
 local function field(address,length)return ffi.string(ffi.cast('const char*',address),length):match('^[^%z]*')or''end
 for group=0,groups-1 do
  local start=base+0x8350C0+group*0xAB4;local rows=memory.getuint32(start+48);if rows>16 then return end
  for row=0,rows-1 do local item=start+52+row*0xA8;lines[#lines+1]=field(item,64)..': '..field(item+64,96)end
 end
 return table.concat(lines,'\n')
end
function org.guard.tick()
 local g=org.guard
 if g.active and org.pending>os.time()and g.valid(g.base,true)and memory.getuint32(g.base+0x834FBC)~=g.oldStamp then
  -- Резервный путь, если FlinUI обработал пакет раньше остальных сетевых hooks.
  local ok,text=pcall(g.cacheText,g.base);local parsed=ok and text and orgParse(text)
  org.pending=0;org.stage='';org.lastStatus=parsed and 'Организация получена из скрытого интерфейса FlinUI.'or'Скрытый ответ получен. Организация не распознана, сохранённое значение не изменено.';g.complete()
 end
 if g.active and (sampGetGamestate()~=3 or os.clock()>=g.deadline or (g.releaseAt and os.clock()>=g.releaseAt))then g.stop()end
end
local function parseFlinStats(bytes)
 if not bytes or bytes[1]~=251 or bytes[2]~=0x6B or bytes[3]~=0 or bytes[4]~=0 or bytes[5]~=0 then return end
 local pos=6
 local function byte()local v=bytes[pos];if not v then error('truncated stats')end;pos=pos+1;return v end
 local function text()
  local length=byte();if pos+length-1>#bytes then error('truncated field')end
  local chars={};for i=pos,pos+length-1 do chars[#chars+1]=string.char(bytes[i])end;pos=pos+length
  return utf8FromGame(table.concat(chars))
 end
 local ok,data=pcall(function()
  local result={kind=byte(),name=text(),subtitle=text(),lines={}}
  result.model=byte()+byte()*256;local groups=byte();if groups>8 then error('invalid groups')end
  for i=1,groups do
   local heading=text();local rows=byte();if rows>16 then error('invalid rows')end
   for j=1,rows do local label=text();local value=text();byte();byte();result.lines[#result.lines+1]=label..': '..value end
  end
  result.text=table.concat(result.lines,'\n');return result
 end)
 if ok then return data end
end

local function orgRefresh()
 if org.pending>0 or sampGetGamestate()~=3 or sampIsChatInputActive() or sampIsDialogActive()then return end
 if not open[0] and type(sampIsCursorActive)=='function'and sampIsCursorActive()then org.lastStatus='Проверка отложена: открыто другое игровое окно.';return end
 local hidden,why=org.guard.begin()
 if not hidden then org.lastStatus=why;return end
 org.pending=os.time()+6;org.stage='menu';org.request=(org.request or 0)+1;org.replied={};org.lastStatus='Скрытый сбор статистики…'
 org.internalStatCommand=true;local wasSending=suite.sending;suite.sending=true
 local ok=pcall(sampSendChat,'/mm');suite.sending=wasSending;org.internalStatCommand=false
 if not ok then org.guard.stop();org.pending=0;org.stage='';org.lastStatus='Запрос не отправлен. Перехват выключен.'end
end
local function orgReply(id,button,row,request,requirePending)
 local key=tostring(id)..':'..tostring(button)..':'..tostring(row)
 if org.replied and org.replied[key]then return end
 org.replied=org.replied or {};org.replied[key]=true
 suite.spawn(function()
  wait(0)
  if org.request==request and sampGetGamestate()==3 and(not requirePending or org.pending>os.time())then sampSendDialogResponse(id,button,row,'')end
 end,'organization')
end
local function orgHandleDialog(id,dialogStyle,title,b1,b2,text)
 if not orgAuto[0] and org.pending==0 then return false end
 local requested=org.pending>os.time();local request=org.request
 local name=lowerUtf8(utf8FromGame(title or ''));local content=utf8FromGame(text or '')
 if name:find('статистик',1,true)then
  local parsed=orgParse(content)
  -- Не передаём бинарные поля и цветовые теги CJSON.
  if not parsed and content:match('^%s*[{%[]') and (content:match('^%s*%{%s*"') or content:match('^%s*%[%s*[{%["]'))then local ok,data=pcall(decodeJson,content);if ok then parsed=orgJson(data)end end
  if requested then
   org.pending=0;org.stage='';org.guard.complete();org.lastStatus=parsed and 'Организация обновлена скрытым запросом.' or 'Организация не распознана. Сохранённое значение не изменено.'
   orgReply(id,0,-1,request,false);return true
  end
  return false
 end
 if requested and org.stage=='menu' and name:find('личное меню',1,true)then
  local index=0;local found
  for line in content:gmatch('[^\r\n]+')do if lowerUtf8(line):find('статистик',1,true)then found=index;break end;index=index+1 end
  if found~=nil then org.stage='stats';orgReply(id,1,found,request,true)
  else org.pending=0;org.stage='';org.guard.stop();org.lastStatus='В личном меню не найден пункт статистики.';orgReply(id,0,-1,request,false)end
  return true
 end
 return false
end
cefOrgBridge.dialog=function(d)return orgHandleDialog(d.id,d.style,d.title,d.button1,d.button2,d.text)end
cefOrgBridge.statsPacket=function(bytes)
 if not bytes or bytes[1]~=251 or bytes[2]~=0x6B or bytes[3]~=0 or bytes[4]~=0 or bytes[5]~=0 then return end
 if not org.guard.active or org.pending<=os.time()then return end -- Ручной CEF не меняется.
 local data=parseFlinStats(bytes);local parsed=data and orgParse(data.text)
 org.pending=0;org.stage='';org.guard.complete()
 org.lastStatus=parsed and 'Организация получена из скрытого CEF-пакета.' or 'Пакет статистики получен скрыто, но организация не распознана. Сохранённое значение не изменено.'
 -- Не блокируем пакет: FlinUI обновляет данные и отправляет штатный /cardui.
 -- Во время нашего запроса отключено только присваивание флага показа.
 return nil
end
cefOrgBridge.packet=function(bytes)
 -- Пакет 0x6B разбирается отдельным бинарным декодером до JSON-ветки.
 if not org.guard.active or org.pending<=os.time()or not bytes or #bytes<8 then return end
 local chars={};for i=6,#bytes do chars[#chars+1]=string.char(bytes[i])end;local raw=table.concat(chars)
 for candidate in raw:gmatch('%b{}')do
  if candidate:match('^%{%s*"') and (candidate:find('"organization"%s*:')or candidate:find('"faction"%s*:')or candidate:find('"fraction"%s*:'))and not candidate:find('[%z\1-\8\11\12\14-\31]')then
   local ok,data=pcall(decodeJson,candidate);if ok and orgJson(data)then org.guard.complete();return end
  end
 end
end
local oldDialog=sampev.onShowDialog
function sampev.onShowDialog(id,dialogStyle,title,b1,b2,text)
 if orgHandleDialog(id,dialogStyle,title,b1,b2,text)then return false end
 if oldDialog then return oldDialog(id,dialogStyle,title,b1,b2,text)end
end

local oldMessage=sampev.onServerMessage
function sampev.onServerMessage(color,text)
 local s=utf8FromGame(text or '')
 if orgAuto[0] then
  if s:find('Вы покинули',1,true) then setOrg(0,0,'увольнение')
  elseif s:find('назначил Вас лидером',1,true) then for id,name in pairs(orgNames) do if id~=0 and s:find(name,1,true) then setOrg(id,nil,'назначение лидером');break end end
  elseif s:find('Вы вступили',1,true) or s:find('Вас уволили',1,true) then org.pending=0;orgRefresh() end
 end
 if oldMessage then return oldMessage(color,text) end
end
local oldCommand=sampev.onSendCommand
function sampev.onSendCommand(text)
 local manual=(text or ''):match('^/(%w+)')
 if (org.pending>0 or org.guard.active) and not org.internalStatCommand and (manual=='mm' or manual=='stats' or manual=='menu' or (manual and manual:find('stat',1,true))) then org.guard.stop(); org.pending=0;org.stage='';org.request=(org.request or 0)+1;org.lastStatus='Открыта ручная статистика.' end
 if rpBypass then return end
 if oldCommand and oldCommand(text)==false then return false end
 if leadership.play(text,false) then return false end
end
local orgLastConnected=false
local orgNextCheck=0
local function orgTick()
 org.guard.tick()
 local connected=sampGetGamestate()==3
 if not connected and orgLastConnected then org.epoch=org.epoch+1;org.busy=false;org.pending=0 end
 if connected and not orgLastConnected then orgNextCheck=os.time()+15 end
 orgLastConnected=connected
 if org.pending>0 and os.time()>org.pending then org.guard.stop();org.pending=0;org.stage='';org.lastStatus='Ответ статистики не получен. Сохранённая организация не изменена.';orgNextCheck=os.time()+300 end
 if connected and orgAuto[0] and os.time()>=orgNextCheck and not sampIsChatInputActive() and not sampIsDialogActive() and not open[0] and not org.busy and not (ui.hasTargetInteraction and ui.hasTargetInteraction()) then orgNextCheck=os.time()+300;orgRefresh() end
end

function ui.roleplayEditor(cmd)
 if not rpBuffers[cmd] then rpBuffers[cmd]=new.char[2048](rpText(cmd)) end
 imgui.SetNextItemWidth(-1)
 imgui.InputTextMultiline('РП##text',rpBuffers[cmd],2048,imgui.ImVec2(-1,125))
 ui.small('По одной строке /me, /do или /todo. Задержка настраивается в «Организация / РП».')
 if ui.m3.button('Сохранить отыгровку') then cfg.roleplay['text_'..cmd]=str(rpBuffers[cmd]):gsub('\r',''):gsub('\n','\\n');saveConfig();toast('Отыгровка сохранена') end
 imgui.SameLine()
 if ui.m3.button('По умолчанию##rp_reset') then cfg.roleplay['text_'..cmd]=nil;rpBuffers[cmd]=new.char[2048](rpText(cmd));saveConfig();toast('Восстановлена стандартная отыгровка') end
end
function ui.faction()
 if org.id==0 then activeTab[0]=0;return end
 ui.wrapped(orgNames[org.id]..' · ранг '..org.rank)
 if org.busy and ui.m3.button('Отменить отыгровку') then org.epoch=org.epoch+1;org.busy=false end
 ui.factionSection=ui.factionSection or 0
 if org.rank<9 then ui.factionSection=0 end
 if ui.m3.button('Действия организации##faction_regular') then ui.factionSection=0 end
 if org.rank>=9 then imgui.SameLine();if ui.m3.button('Руководство · 9–10##faction_leaders') then ui.factionSection=1 end end
 imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##org_search','Поиск команды или действия',orgSearch,128)
 local list=ui.factionSection==1 and leadership.commands or factionSets[orgTypes[org.id]]
 if not list then ui.wrapped('Список повседневных команд этой организации пока не предоставлен.',ui.muted);return end
 for cmd in list:gmatch('%S+') do
  local title=desc[cmd] or ('Команда /'..cmd)
  if lowerUtf8(cmd..' '..title):find(lowerUtf8(str(orgSearch)),1,true) then
   imgui.PushIDStr(cmd)
   if imgui.CollapsingHeader('/'..cmd..' — '..title) then
    ui.wrapped('/'..cmd..(syntax[cmd] or ' · параметры уточняются в серверной подсказке'))
    if cmd~='fstats' or org.rank>=9 then if ui.m3.button('Ввести команду') then prepareChat('/'..cmd..' ') end else ui.label('Требуется ранг 9') end
    ui.roleplayEditor(cmd)
   end
   imgui.PopID()
  end
 end
end

-- Публичные правила форума: локальный кэш, отдельная вкладка каждой темы.
local rules={items={},busy=false,status='',selected=1,queue={},seen={},count=0}
local rulesPath=getWorkingDirectory()..'\\config\\nova_rules.json'
local rulesSearch=new.char[128]()
local function readRules()
 for _,path in ipairs({rulesPath,rulesPath..'.bak',getWorkingDirectory()..'\\resource\\flin_nova\\rules_seed.json'}) do
  local f=io.open(path,'rb')
  if f then local raw=f:read('*a');f:close();raw=raw:gsub('^\239\187\191','');if raw:match('^%s*[%[{]') then local ok,data=pcall(decodeJson,raw);if ok and type(data)=='table' and #data>0 then rules.items=data;return end end end
 end
end
readRules()
-- HTML преобразуется в текст с границами абзацев, списков и строк таблиц.
local function ruleCodepoint(n)
 if not n or n<1 or n>1114111 or (n>=55296 and n<=57343) then return '' end
 if n==8203 or n==65279 then return '' end
 if n==160 then return ' ' end
 if n<128 then return string.char(n) end
 if n<2048 then return string.char(192+math.floor(n/64),128+n%64) end
 if n<65536 then return string.char(224+math.floor(n/4096),128+math.floor(n/64)%64,128+n%64) end
 return string.char(240+math.floor(n/262144),128+math.floor(n/4096)%64,128+math.floor(n/64)%64,128+n%64)
end
local function decodeRuleEntities(text)
 local entities={nbsp=' ',amp='&',quot='"',apos="'",lt='<',gt='>',ndash='–',mdash='—',hellip='…',laquo='«',raquo='»',bull='•',lsquo='‘',rsquo='’',ldquo='“',rdquo='”',zwj='',zwnj='',ZeroWidthSpace=''}
 return (text:gsub('&#[xX]([%da-fA-F]+);',function(n) return ruleCodepoint(tonumber(n,16)) end):gsub('&#(%d+);',function(n) return ruleCodepoint(tonumber(n)) end):gsub('&([%a]+);',function(n) return entities[n] or ('&'..n..';') end))
end
local function normalizeRuleText(text)
 text=decodeRuleEntities(text or ''):gsub('\r\n','\n'):gsub('\r','\n'):gsub('\194\160',' '):gsub('\226\128\139',''):gsub('\239\187\191','')
 -- U+2500..U+257F: декоративные рамки форума, отсутствующие в игровом шрифте.
 text=text:gsub('\226[\148\149][\128-\191]','-')
 text=text:gsub('[ \t]+',' '):gsub(' *\n *','\n')
 local out={}
 for line in (text..'\n'):gmatch('(.-)\n') do
  if not (line:match('^[%s%?%-_=]+$') and #line>=3) then out[#out+1]=line end
 end
 text=table.concat(out,'\n'):gsub('\n\n\n+','\n\n')
 return text:match('^%s*(.-)%s*$') or ''
end
local function htmlText(text)
 text=(text or ''):gsub('<!%-%-.-%-%->',''):gsub('<script[%s>].-</script%s*>',''):gsub('<style[%s>].-</style%s*>','')
 -- Переводы строк в исходном HTML сами по себе не являются абзацами.
 text=text:gsub('[\r\n\t]+',' ')
 text=text:gsub('<[bB][rR]%s*/?>','\n'):gsub('</[pP]%s*>','\n\n'):gsub('<[pP]%s[^>]*>','\n\n'):gsub('<[pP]>','\n\n')
 text=text:gsub('<[dD][iI][vV][^>]*>','\n'):gsub('</[dD][iI][vV]%s*>','\n\n')
 text=text:gsub('<[lL][iI][^>]*>','\n• '):gsub('</[lL][iI]%s*>','\n'):gsub('</[uUoO][lL]%s*>','\n\n')
 text=text:gsub('<[hH][1-6][^>]*>','\n\n'):gsub('</[hH][1-6]%s*>','\n\n')
 text=text:gsub('</[tT][rR]%s*>','\n'):gsub('</[tT][dDhH]%s*>','  |  '):gsub('<[^>]+>','')
 return normalizeRuleText(text)
end
local function ruleBlocks(text)
 local blocks={}
 for line in normalizeRuleText(text):gmatch('[^\n]+') do
  line=line:gsub(' (%d+%.%d+[%d%.]*%s+)','\n%1')
  for part in line:gmatch('[^\n]+') do
   local t=part:match('^%s*(.-)%s*$');local low=lowerUtf8(t);local kind,level='text',0
   if #t<220 and (low:match('^%d*[%s%.%-]*устав') or low:match('^конституц') or low:match('^кодекс')) then kind,level='heading',1
   elseif #t<160 and low:match('^%d+%.%s+') and (low:find('повыш',1,true) or low:find('информац',1,true) or low:find('памятк',1,true) or low:find('тариф',1,true) or low:find('правила',1,true)) then kind,level='heading',1
   elseif #t<240 and (low:match('^глава[%s%?№%d]') or low:match('^раздел[%s%?№%d]') or low:match('^часть[%s%?№%d]')) then kind,level='heading',2
   elseif #t<200 and low:match('^статья%s') then kind,level='heading',3
   elseif t:match('^%d+%.%d') then kind='point' end
   blocks[#blocks+1]={kind=kind,level=level,text=t}
  end
 end
 local i=1
 while i<#blocks do
  local block,nextBlock=blocks[i],blocks[i+1]
  if block.kind=='heading' and block.level==2 and lowerUtf8(block.text):match('^глава%s+[ivxlc%d№%.%?%s]+$') and nextBlock.kind=='text' and #nextBlock.text<140 then block.text=block.text..' · '..nextBlock.text;table.remove(blocks,i+1) end
  i=i+1
 end
 for i,block in ipairs(blocks) do
  if block.kind=='heading' then
   local scope={block.text};local last=i
   for j=i+1,#blocks do
    if blocks[j].kind=='heading' and blocks[j].level<=block.level then break end
    scope[#scope+1]=blocks[j].text;last=j
   end
   block.scopeText=table.concat(scope,'\n\n');block.last=last
  end
 end
 return blocks
end

local function extractRuleBody(html)
 local _,first=html:find('<div[^>]-class="bbWrapper"[^>]*>')
 if not first then return nil end
 local depth=1;local pos=first+1
 while depth>0 do
  local a,b,closing,tag=html:find('<(/?)([%w]+)[^>]*>',pos)
  if not a then return nil end
  if tag:lower()=='div' then depth=depth+(closing=='/' and -1 or 1) end
  if depth==0 then return html:sub(first+1,a-1) end
  pos=b+1
 end
end

-- Служебные префиксы XenForo не являются частью названия документа.
local function stripForumBadges(title)
 return (title or ''):gsub('<span[^>]-class="label[^"]*"[^>]*>.-</span>','')
end
local function cleanRuleTitle(title)
 title=normalizeRuleText(title or ''):gsub('\n',' ')
 for _=1,3 do
  local changed=false
  for _,prefix in ipairs({'Важно','Важное','Закреплено'}) do
   if title:sub(1,#prefix)==prefix then
    local rest=title:sub(#prefix+1)
    if rest=='' or rest:match('^[%s:|]') then title=rest:gsub('^[%s:|]+','');changed=true;break end
   end
  end
  if not changed then break end
 end
 return title~='' and title or 'Документ'
end
local function documentSection(title,url)
 local t=lowerUtf8(title or '')
 if t:find('конституц',1,true) or t:find('кодекс',1,true) or t:find('закон',1,true) or (url or ''):find('zakonodatel',1,true) then return 'Законодательство' end
 if t:find('faq',1,true) or t:find('f.a.q',1,true) or t:find('полезн',1,true) or t:find('инструкц',1,true) or t:find('повышен',1,true) or t:find('руководств',1,true) or t:find('мануал',1,true) or t:find('сотрудников мю',1,true) then return 'FAQ и инструкции' end
 return 'Правила и уставы'
end
local function canonicalDocumentUrl(url,kind)
 url=decodeRuleEntities(url or '')
 if url:sub(1,7)=='/forum/' then url='https://flin-rp.online'..url end
 if not url:match('^https://flin%-rp%.online/forum/') then return nil end
 if kind=='thread' then return url:match('^(https://flin%-rp%.online/forum/threads/[^/]+%.%d+/)') end
 if kind=='forum' then
  local base= url:match('^(https://flin%-rp%.online/forum/forums/[^/]+%.%d+/)')
  if not base then return nil end
  local page=url:match('/page%-(%d+)')
  return base..(page and ('page-'..page) or '')
 end
end
for _,item in ipairs(rules.items) do
 item.title=cleanRuleTitle(item.title)
 item.section=documentSection(item.title,item.url)
 item.url=canonicalDocumentUrl(item.url,'thread') or item.url
end
local function ruleGroup(url)
 if url:find('mafii',1,true) or url:find('bandy',1,true) or url:find('gang',1,true) then return 'Криминальные' end
 return 'Государственные'
end
local function enqueueRule(url,kind,group)
 url=canonicalDocumentUrl(url,kind)
 if not url then return end
 local key=kind=='thread' and ('thread:'..(url:match('%.(%d+)/$') or url)) or url
 if rules.seen[key] then return end
 rules.seen[key]=true;rules.queue[#rules.queue+1]={url=url,kind=kind,group=group}
end
local function isReferenceTopic(title)
 local t=lowerUtf8(title)
 -- Заявления и личные отчёты не относятся к справочным документам.
 if t:find('жалоб',1,true) or t:find('заявлен',1,true) or t:find('отчет для',1,true) or t:find('отчёт для',1,true) or t:find('отчетность',1,true) or t:find('отчётность',1,true) then return false end
 for _,word in ipairs({'правил','устав','конституц','кодекс','закон','регламент','полезн','faq','f.a.q','мануал','manual','сотрудников мю','инструкц','руководств','положени','система повыш','тариф','прайс','термин','должност','постановлен','методич','информац'}) do
  if t:find(word,1,true) then return true end
 end
 return false
end
local function scanRules(html,group)
 for attrs,body in html:gmatch('<a(%s[^>]-)>(.-)</a>') do
  local url=attrs:match('href="([^"]+)"')
  if url then
   local title=cleanRuleTitle(htmlText(stripForumBadges(body)))
   if url:find('/threads/',1,true) and isReferenceTopic(title) then enqueueRule(url,'thread',group)
   elseif url:find('/forums/',1,true) then
    -- Только реальные дочерние узлы, без ограничения номеров разделов.
    if attrs:find('node-description',1,true) or attrs:find('subNodeLink',1,true) then enqueueRule(url,'forum',group)
    elseif attrs:find('pageNav-jump--next',1,true) or attrs:find('rel="next"',1,true) then enqueueRule(url,'forum',group) end
   end
  end
 end
end
function suite.saveRules()
 local ok,json=pcall(encodeJson,rules.items);if not ok then return false end
 local f=io.open(rulesPath..'.tmp','wb');if not f then return false end
 f:write(json);f:close();os.remove(rulesPath..'.bak');os.rename(rulesPath,rulesPath..'.bak')
 if not os.rename(rulesPath..'.tmp',rulesPath) then os.rename(rulesPath..'.bak',rulesPath);return false end
 suite.indexDirty=true;return true
end
local function updateRules(singleTopic)
 if rules.busy then rules.cancel=true;rules.status='Останавливаю обновление…';return end
 rules.busy=true;rules.cancel=false;rules.queue={};rules.seen={};rules.loaded=0;rules.failed=0;rules.count=0
 if singleTopic then enqueueRule(singleTopic.url,'thread',singleTopic.group)
 else
  for _,entry in ipairs(rules.items) do enqueueRule(entry.url,'thread',entry.group) end
  for _,seed in ipairs({'organy-vlasti-shtata-flin.87','zakonodatel-stvo-shtata-flin.84','pravitel-stvo.18','ministerstvo-yustitsii.19','ministerstvo-oborony.25','ministerstvo-zdravookhraneniya.26','sredstva-massovoi-informatsii.30','mafii.37','bandy.41'}) do enqueueRule('/forum/forums/'..seed..'/','forum',ruleGroup(seed)) end
 end
 suite.spawn(function()
  while #rules.queue>0 and rules.count<110 and not rules.cancel do
   local item=table.remove(rules.queue,1);rules.count=rules.count+1
   rules.status='Обновлено: '..rules.loaded..' · осталось: '..#rules.queue
   local path=getWorkingDirectory()..'\\config\\nova_forum_request.tmp';os.remove(path)
   local done=false
   local ok=pcall(downloadUrlToFile,item.url,path,function(_,status)if status==6 or status==58 then done=true end end)
   local deadline=os.time()+12
   while ok and not done and os.time()<deadline and not rules.cancel do wait(100) end
   local f=done and io.open(path,'rb') or nil;local processed=false
   if f then
    local html=f:read('*a');f:close()
    if item.kind=='forum' then
     if html:find('structItem',1,true) or html:find('node%-list') then scanRules(html,item.group);processed=true end
    else
     local body=extractRuleBody(html)
     if body then
      local title=cleanRuleTitle(htmlText(stripForumBadges(html:match('<h1[^>]*>(.-)</h1>') or item.url)))
      local entry={url=item.url,title=title,text=htmlText(body),format=3,group=item.group,section=documentSection(title,item.url),updated=os.date('%d.%m.%Y %H:%M')}
      if #entry.text>30 then
       local found=false;local id=item.url:match('%.(%d+)/$')
       for i,v in ipairs(rules.items) do if v.url==item.url or (id and v.url:match('%.(%d+)/')==id) then rules.items[i]=entry;found=true;break end end
       if not found then rules.items[#rules.items+1]=entry end
       rules.loaded=rules.loaded+1;processed=true;suite.saveRules()
      end
     end
    end
   end
   if not processed and not rules.cancel then rules.failed=rules.failed+1 end
   os.remove(path);wait(100)
  end
  rules.busy=false;rules.cancel=false
  rules.status='Документов: '..#rules.items..' · обновлено: '..rules.loaded..(rules.failed>0 and (' · ошибок: '..rules.failed) or '')
  cfg.main.document_catalog=9;saveConfig();suite.saveRules()
 end, 'rules')
end

local documentTypeFilter=0
local documentTypes={'Все документы','Законодательство','Правила и уставы','FAQ и инструкции'}
local ruleOnlyMatches=new.bool(true)
local ruleQueryPrevious=''
local ruleReaderKey=''
local ruleRendered={}
local ruleOrganization='Все организации'
local ruleExpanded=false
local function documentOrganization(item)
 local t=lowerUtf8((item.title or '')..' '..(item.url or ''))
 if t:find('здравоохран',1,true) or t:find('медицин',1,true) or t:find('больниц',1,true) then return 'Минздрав' end
 if t:find('mass media',1,true) or t:find('mass-media',1,true) or t:find('радиоцентр',1,true) or t:find('радиостанц',1,true) then return 'СМИ' end
 if t:find('мю',1,true) or t:find('sotrudnikov-myu',1,true) or t:find('федеральное бюро',1,true) or t:find('federal-noye-byuro',1,true) or t:find('фбр',1,true) or t:find('fbi',1,true) or t:find('юстиц',1,true) or t:find('полиц',1,true) or t:find('police',1,true) then return 'Министерство юстиции' end
 if t:find('обороны',1,true) or t:find('oborony',1,true) or t:find('гварди',1,true) or t:find('армии',1,true) then return 'Нацгвардия' end
 if t:find('автошкол',1,true) or t:find('лицензер',1,true) then return 'Автошкола' end
 if t:find('тюрьм',1,true) or t:find('фсин',1,true) then return 'Тюрьма' end
 if t:find('байкер',1,true) or t:find('bikers',1,true) then return 'Байкеры' end
 if t:find('мафи',1,true) or t:find('mafii',1,true) or t:find('стрел',1,true) then return 'Мафии' end
 if t:find('гетто',1,true) or t:find('ghetto',1,true) or t:find('капт',1,true) or t:find('банд',1,true) then return 'Банды' end
 if item.section=='Законодательство' or t:find('правительств',1,true) or t:find('мэр',1,true) then return 'Правительство' end
 return 'Общие документы'
end
local ruleOrganizationNames={'Все организации','Правительство','Министерство юстиции','Минздрав','Нацгвардия','СМИ','Автошкола','Тюрьма','Мафии','Банды','Общие документы'}
for _,item in ipairs(rules.items) do item.organization=documentOrganization(item) end
function ui.ruleScope()
 local scopes={police='Министерство юстиции',fbi='Министерство юстиции',medic='Минздрав',army='Нацгвардия',government='Правительство',news='СМИ',prison='Тюрьма',school='Автошкола',mafia='Мафии',gang='Банды',bikers='Байкеры'}
 return scopes[orgTypes[org.id]]
end
function ui.documentVisible(item)
 if type(item)~='table' then return false end
 local section=item.section or documentSection(item.title,item.url)
 if section=='Законодательство' then return true end
 local organization=documentOrganization(item)
 return organization=='Общие документы' or organization==ui.ruleScope()
end

local function ruleMatches(item,query)
 if not ui.documentVisible(item) then return false end
 if documentTypeFilter>0 and (item.section or documentSection(item.title,item.url))~=documentTypes[documentTypeFilter+1] then return false end
 return query=='' or lowerUtf8((item.title or '')..' '..(item.text or '')):find(query,1,true)~=nil
end

-- Единая рабочая область для документов, заметок, задач и напоминаний.
local workspaceChoice=-1
local informationChoice=0
local function hubTabs(id,labels,choice)
 local width=imgui.GetContentRegionAvail().x
 local x=0
 for i,label in ipairs(labels) do
  local buttonWidth=imgui.CalcTextSize(label).x+28
  if i>1 and x+buttonWidth<=width then imgui.SameLine() else x=0 end
  local selected=choice==i-1
  if selected then imgui.PushStyleColor(imgui.Col.Button,ui.accent(.30)) end
  if ui.m3.button(label..'##'..id..i,imgui.ImVec2(buttonWidth,34)) then choice=i-1 end
  if selected then imgui.PopStyleColor() end
  x=x+buttonWidth+12
 end
 imgui.Spacing();imgui.Separator();imgui.Spacing()
 return choice
end
function ui.workspace()
 workspaceChoice=hubTabs('workspace',{'Правила и FAQ','Заметки и задачи','Напоминания'},workspaceChoice)
 if workspaceChoice==0 then ui.rules()
 elseif workspaceChoice==1 then ui.notebook()
 else ui.reminders() end
end
function ui.information()
 informationChoice=hubTabs('information',{'О скрипте','Команды сервера'},informationChoice)
 if informationChoice==0 then ui.about() else ui.catalog() end
end

local wheel
do
-- Круг взаимодействия фиксирует цель при открытии и проверяет её перед отправкой.
cfg.wheel=cfg.wheel or {}
wheel={visible=false,input=nil,page='civil',target=nil,actions={},geometry={},mode=new.int(math.max(0,math.min(2,tonumber(cfg.wheel['mode_'..org.id]) or 0))),enabled=new.bool(cfg.wheel.enabled~=false),amount=new.char[32](),params=new.char[192](),error='',openedAt=0,orgId=org.id}
cfg.wheel.key=tonumber(cfg.wheel.key) or 0x58
cfg.wheel.distance=math.max(3,math.min(15,tonumber(cfg.wheel.distance) or 6))
wheel.distance=new.int(cfg.wheel.distance)
wheel.defaultSkins={police='280,281,282,283,284,285,288',fbi='286',army='287',medic='274,275,276'}
wheel.actionIcons={cuff=fa.ICON_FA_LINK,uncuff=fa.ICON_FA_UNLINK,convoy=fa.ICON_FA_WALKING,frisk=fa.ICON_FA_SEARCH,cput=fa.ICON_FA_CAR,arrest=fa.ICON_FA_GAVEL,heal=fa.ICON_FA_MEDKIT,reanimate=fa.ICON_FA_HEARTBEAT,givemedcard=fa.ICON_FA_NOTES_MEDICAL,udo=fa.ICON_FA_ID_CARD}
wheel.civil={
 {title='Передать\nденьги',cmd='pay',input='money',icon=fa.ICON_FA_MONEY_BILL_WAVE},
 {title='Показать\nпаспорт',cmd='pass',icon=fa.ICON_FA_ID_CARD},
 {title='Показать\nмедкарту',cmd='medcard',icon=fa.ICON_FA_NOTES_MEDICAL},
 {title='Показать\nлицензии',cmd='license',icon=fa.ICON_FA_FILE_ALT},
 {title='Документы\nна авто',cmd='carpass',icon=fa.ICON_FA_CAR}
}
wheel.faction={
 police={{'Наручники','cuff'},{'Снять\nнаручники','uncuff'},{'Сопровождать','convoy'},{'Обыскать','frisk'},{'Посадить\nв транспорт','cput'},{'Арестовать','arrest'}},
 fbi={{'Наручники','cuff'},{'Снять\nнаручники','uncuff'},{'Сопровождать','convoy'},{'Обыскать','frisk'},{'Посадить\nв транспорт','cput'},{'Арестовать','arrest'}},
 medic={{'Лечение','heal','params'},{'Медкарта','givemedcard','params'},{'Страховка','medins','params'},{'Лечение\nзависимости','healaddict','params'},{'Лечение\nболезни','healdisease','params'},{'Реанимация','reanimate','params'}},
 army={{'Удостоверение','udo','params'},{'Пропуск','givearmykey'},{'Выдать форму','sellskin','price'}},
 news={{'Удостоверение','udo','params'},{'Пропуск','givenewskey','params'},{'Статистика\nсотрудника','rstats','params'}},
 government={{'Паспорт','givepassport','params'},{'Наручники','cuff'},{'Снять\nнаручники','uncuff'},{'Сопровождать','convoy'},{'Освободить','unarrest','params'},{'Лицензия\nадвоката','selllawyerlic','params'}},
 prison={{'Наручники','cuff'},{'Снять\nнаручники','uncuff'},{'Сопровождать','convoy'},{'Обыскать','frisk'},{'Лечение','heal','params'},{'Добавить\nсрок','addtime','params'}},
 mafia={{'Связать','tie','params'},{'Развязать','untie','params'},{'Кляп','gag','params'},{'Снять кляп','ungag','params'},{'В транспорт','cput'},{'Ограбить','rob','params'}},
 gang={{'В транспорт','cput'},{'Продать\nоружие','sellgun','params'},{'Высадить','geject','params'}}
}
function wheel.model()
 if not doesCharExist(PLAYER_PED) then return -1 end
 return getCharModel(PLAYER_PED)
end
function wheel.inUniform()
 if org.id==0 then return false end
 if wheel.mode[0]==1 then return true elseif wheel.mode[0]==2 then return false end
 local model=wheel.model()
 if type(org.onDuty)=='boolean' and org.dutyModel==model then return org.onDuty end
 local kind=orgTypes[org.id] or ''
 local skins=cfg.wheel['skins_'..kind] or wheel.defaultSkins[kind] or ''
 for id in tostring(skins):gmatch('%d+') do if tonumber(id)==model then return true end end
 return false
end
function wheel.eligible()
 return org.id~=0 and wheel.inUniform() and wheel.faction[orgTypes[org.id]]~=nil
end
function wheel.valid(target,checkUniform)
 if not target or sampGetGamestate()~=3 or org.epoch~=target.epoch or not sampIsPlayerConnected(target.id) then return false end
 if sampGetPlayerNickname(target.id)~=target.nickname then return false end
 local found,ped=sampGetCharHandleBySampPlayerId(target.id)
 if not found or not doesCharExist(ped) or not doesCharExist(PLAYER_PED) or isCharDead(ped) or isCharDead(PLAYER_PED) then return false end
 local x,y,z=getCharCoordinates(PLAYER_PED);local px,py,pz=getCharCoordinates(ped)
 if (x-px)^2+(y-py)^2+(z-pz)^2>(tonumber(cfg.wheel.distance) or 6)^2 then return false end
 if checkUniform and (org.id~=target.org or not wheel.eligible()) then return false end
 return true
end
function wheel.close()wheel.visible=false;wheel.input=nil;wheel.inputFocus=false;wheel.error='';wheel.releaseArmed=false;wheel.releasePending=false end
function wheel.setPage(page)
 wheel.page=page;wheel.actions={};wheel.geometry={}
 if page=='org' and wheel.eligible() then
  for _,entry in ipairs(wheel.faction[orgTypes[org.id]]) do
   wheel.actions[#wheel.actions+1]={title=entry[1],cmd=entry[2],input=entry[3],faction=true,icon=wheel.actionIcons[entry[2]] or fa.ICON_FA_USER_COG}
  end
  wheel.actions[#wheel.actions+1]={title='Гражданские\nдействия',switch='civil',icon=fa.ICON_FA_ID_CARD}
 else
  for _,entry in ipairs(wheel.civil) do wheel.actions[#wheel.actions+1]=entry end
 end
end
function wheel.openTarget()
 if sampGetGamestate()~=3 or not doesCharExist(PLAYER_PED) then return end
 local aimed,ped=getCharPlayerIsTargeting(PLAYER_HANDLE)
 if not aimed or not doesCharExist(ped) then toast('Наведи прицел на игрока, удерживая ПКМ');return end
 local found,id=sampGetPlayerIdByCharHandle(ped)
 local selfFound,selfId=sampGetPlayerIdByCharHandle(PLAYER_PED)
 if not found or (selfFound and id==selfId) or not sampIsPlayerConnected(id) then toast('Под прицелом должен быть другой игрок');return end
 local target={id=id,nickname=sampGetPlayerNickname(id),org=org.id,epoch=org.epoch,model=wheel.model()}
 if not wheel.valid(target,false) then toast('Игрок слишком далеко или недоступен');return end
 wheel.target=target;wheel.initialFaction=wheel.eligible();wheel.input=nil;wheel.error='';wheel.visible=true;wheel.openedAt=os.clock();wheel.releaseArmed=true;wheel.releasePending=false
 wheel.setPage(wheel.initialFaction and 'org' or 'civil')
 suite.spawn(function() wait(0);if wheel.visible and type(setCursorPos)=='function' then local w,h=getScreenResolution();setCursorPos(w/2,h/2) end end, 'wheel_cursor')
end
function wheel.execute(action,suffix)
 if wheel.pending then return end
 local target=wheel.target
 if not wheel.valid(target,action.faction) then wheel.close();toast('Цель или служебный статус изменились. Наведись снова.');return end
 if suffix and (suffix:find('[\r\n]') or suffix:sub(1,1)=='/') then wheel.error='Введи параметры одной команды, без новой строки';return end
 local command,errorText=suite.wheelCommand(action,target,suffix)
 if not command then wheel.error=errorText;return end
 local encoded=cp1251:decode(command)
 wheel.pending=true
 wheel.close()
 suite.spawn(function()
  wait(120)
  wheel.pending=false
  local validate=function() return wheel.valid(target,action.faction) end
  if not validate() then toast('Выбранный игрок больше недоступен');return end
  if not leadership.play(encoded,true,validate) then rpBypass=true;sampSendChat(encoded);rpBypass=false;suite.commandSent(encoded,'круговое меню') end
 end, 'wheel_action')
end
function wheel.choose(action)
 if not action then return end
 if action.switch then wheel.setPage(action.switch);return end
 if action.input then
  wheel.visible=false;wheel.input=action;wheel.inputFocus=true;wheel.error='';wheel.releaseArmed=false;wheel.releasePending=false
  ffi.fill(wheel.amount,ffi.sizeof(wheel.amount));ffi.fill(wheel.params,ffi.sizeof(wheel.params))
 else wheel.execute(action,'')end
end
function wheel.trackRelease()
 -- ПКМ уже удерживается при открытии. Выбор выполняется в отрисовке,
 -- где курсор и сектор вычислены для текущего кадра, без задержки на кадр.
 if isKeyDown(0x02)then wheel.releaseArmed=true
 elseif wheel.releaseArmed then wheel.releaseArmed=false;wheel.releasePending=true end
end
function wheel.selectAt(hover,distance,inner)
 local released=wheel.releasePending==true;wheel.releasePending=false
 local clicked=not released and os.clock()-wheel.openedAt>.2 and imgui.IsMouseClicked(0)
 if not released and not clicked then return end
 if hover>0 and wheel.actions[hover]then wheel.choose(wheel.actions[hover])
 elseif distance<inner and wheel.page=='civil'and wheel.initialFaction then wheel.setPage('org')
 elseif released or distance<inner then wheel.close()end
end
function wheel.tick()
 wheel.attempted=false
 if wheel.orgId~=org.id then wheel.orgId=org.id;wheel.mode[0]=math.max(0,math.min(2,tonumber(cfg.wheel['mode_'..org.id])or 0))end
 if wheel.visible or wheel.input then
  if not wheel.valid(wheel.target,false)then wheel.close();toast('Взаимодействие закрыто: цель недоступна');return end
  if wasKeyPressed(0x1B)or(wheel.visible and wasKeyPressed(cfg.wheel.key))then wheel.close();return end
  if wheel.page=='org'and not wheel.eligible()and wheel.visible then wheel.initialFaction=false;wheel.setPage('civil')end
  if wheel.visible then wheel.trackRelease()end
  return
 end
 if wheel.pending or suite.searchOpen or suite.hudMoving or suite.consumed or suite.task or not wheel.enabled[0]or capture.kind~=''or open[0]or ctimeMoveMode or sampGetGamestate()~=3 or sampIsChatInputActive()or sampIsDialogActive()then return end
 if isKeyDown(0x02)and wasKeyPressed(cfg.wheel.key)then wheel.attempted=true;wheel.openTarget()end
end
function wheel.submitInput(action)
 if wheel.pending or wheel.input~=action then return end
 local numeric=action.input=='money'or action.input=='price'
 local value=numeric and str(wheel.amount):match('^%s*(.-)%s*$')or str(wheel.params)
 if numeric and(not value:match('^%d+$')or #value>10 or tonumber(value)<1 or tonumber(value)>2147483647)then
  wheel.error='Нужно целое положительное число до 2147483647';return
 end
 wheel.execute(action,value)
end

function wheel.quad(cx,cy,inner,outer,a,b)
 local points=ffi.new('ImVec2[4]')
 points[0].x=cx+math.cos(a)*inner;points[0].y=cy+math.sin(a)*inner
 points[1].x=cx+math.cos(a)*outer;points[1].y=cy+math.sin(a)*outer
 points[2].x=cx+math.cos(b)*outer;points[2].y=cy+math.sin(b)*outer
 points[3].x=cx+math.cos(b)*inner;points[3].y=cy+math.sin(b)*inner
 return points
end
function wheel.drawBand(draw,quads,color)
 -- Общие рёбра ячеек не сглаживаются отдельно: иначе на дуге видны полосы.
 local flags=tonumber(draw.Flags)
 if flags and flags%4>=2 then draw.Flags=flags-2 end -- ImDrawListFlags_AntiAliasedFill
 for _,points in ipairs(quads) do draw:AddConvexPolyFilled(points,4,color) end
 if flags then draw.Flags=flags end
end
function wheel.draw()
 local screen=imgui.GetIO().DisplaySize;local cx,cy=screen.x/2,screen.y/2
 local radius=math.max(110,math.min(214,math.min(screen.x,screen.y)*.32));local inner=radius*.35
 local count=#wheel.actions;if count==0 then return end
 local step=math.pi*2/count;local mouse=imgui.GetMousePos();local dx,dy=mouse.x-cx,mouse.y-cy
 local distance=math.sqrt(dx*dx+dy*dy)
 local hover=distance>=inner and distance<=radius and (math.floor(((math.atan2(dy,dx)+math.pi/2+step/2)%(math.pi*2))/step)+1) or 0
 local flags=imgui.WindowFlags.NoDecoration+imgui.WindowFlags.NoBackground+imgui.WindowFlags.NoSavedSettings+imgui.WindowFlags.NoMove
 imgui.SetNextWindowPos(imgui.ImVec2(0,0),imgui.Cond.Always);imgui.SetNextWindowSize(screen,imgui.Cond.Always)
 imgui.Begin('##nova_radial_menu',nil,flags)
 local draw=imgui.GetWindowDrawList();local key=count..':'..screen.x..':'..screen.y
 if wheel.geometryKey~=key then wheel.geometry={};wheel.geometryKey=key end
 for i,action in ipairs(wheel.actions) do
  local start=-math.pi/2-step/2+(i-1)*step+.018;local finish=start+step-.036
  if not wheel.geometry[i] then
   wheel.geometry[i]={}
   for part=0,15 do wheel.geometry[i][part+1]=wheel.quad(cx,cy,inner+3,radius,start+(finish-start)*part/16,start+(finish-start)*(part+1)/16) end
  end
  local color=imgui.ColorConvertFloat4ToU32(hover==i and ui.accent(.88) or imgui.ImVec4(.055,.068,.093,.97))
  wheel.drawBand(draw,wheel.geometry[i],color)
  local angle=-math.pi/2+(i-1)*step;local middle=radius*.69
  local x,y=cx+math.cos(angle)*middle,cy+math.sin(angle)*middle
  local slot=math.max(38,math.min(110,(radius-inner)*.88,2*middle*math.sin(step/2)*.78))
  ui.m3.centered(draw,x,y-23,action.icon or '',uiFonts.title or uiFonts.body,20,slot)
  local labelFont=uiFonts.body or imgui.GetFont();local labelSize=labelFont.FontSize or 13
  for row,line in ipairs(ui.m3.sectorLabel(action.title,labelFont,slot))do ui.m3.centered(draw,x,y+3+(row-1)*(labelSize+2),line,labelFont,labelSize,slot)end
 end
 draw:AddCircleFilled(imgui.ImVec2(cx,cy),inner-4,imgui.ColorConvertFloat4ToU32(imgui.ImVec4(.035,.043,.06,.98)),40)
 local center='ID '..wheel.target.id..'\n'..(wheel.page=='civil' and wheel.initialFaction and 'Назад' or 'Закрыть');local size=imgui.CalcTextSize(center)
 draw:AddText(imgui.ImVec2(cx-size.x/2,cy-size.y/2),imgui.ColorConvertFloat4ToU32(ui.text),center)
 local title=wheel.page=='org' and 'ДЕЙСТВИЯ ОРГАНИЗАЦИИ' or 'ГРАЖДАНСКИЕ ДЕЙСТВИЯ';size=imgui.CalcTextSize(title)
 draw:AddText(imgui.ImVec2(cx-size.x/2,cy-radius-40),imgui.ColorConvertFloat4ToU32(ui.accent()),title)
 local footer=utf8FromGame(wheel.target.nickname)..' · ID '..wheel.target.id..'\nОтпусти ПКМ — выбрать · Esc — закрыть';size=imgui.CalcTextSize(footer)
 draw:AddText(imgui.ImVec2(cx-size.x/2,cy+radius+18),imgui.ColorConvertFloat4ToU32(ui.text),footer)
 wheel.selectAt(hover,distance,inner)
 imgui.End()
end
function wheel.drawInput()
 local action=wheel.input;if not action then return end
 local size=imgui.GetIO().DisplaySize
 imgui.SetNextWindowSize(imgui.ImVec2(math.min(460,size.x-32),0),imgui.Cond.Always)
 imgui.SetNextWindowPos(imgui.ImVec2(size.x/2,size.y/2),imgui.Cond.Always,imgui.ImVec2(.5,.5))
 imgui.Begin('##nova_radial_input',nil,imgui.WindowFlags.NoTitleBar+imgui.WindowFlags.NoResize+imgui.WindowFlags.AlwaysAutoResize+imgui.WindowFlags.NoSavedSettings)
 ui.heading((action.title:gsub('\n',' ')))
 ui.wrapped(utf8FromGame(wheel.target.nickname)..' · ID '..wheel.target.id,ui.muted)
 local numeric=action.input=='money'or action.input=='price'
 ui.label(numeric and(action.input=='money'and'Сумма перевода'or'Стоимость формы')or'Дополнительные параметры, если требуются сервером')
 imgui.SetNextItemWidth(-1)
 if wheel.inputFocus then imgui.SetKeyboardFocusHere();wheel.inputFocus=false end
 local submitted
 if numeric then submitted=imgui.InputText('##radial_amount',wheel.amount,32,imgui.InputTextFlags.EnterReturnsTrue)
 else submitted=imgui.InputText('##radial_params',wheel.params,192,imgui.InputTextFlags.EnterReturnsTrue)end
 ui.small(suite.wheelCommand(action,wheel.target,numeric and str(wheel.amount)or str(wheel.params))or'Заполни параметры команды')
 if wheel.error~=''then ui.wrapped(wheel.error,imgui.ImVec4(1,.4,.45,1))end
 local clicked=ui.primary(action.input=='money'and'Передать деньги##radial_send'or'Выполнить##radial_send',-1,35)
 if submitted or clicked then wheel.submitInput(action)end
 ui.small('Enter — подтвердить · Esc — отменить')
 if ui.m3.button('Отмена##radial_cancel',imgui.ImVec2(-1,32))then wheel.close()end
 imgui.End()
end

local radialFrame=imgui.OnFrame(function() return wheel.visible or wheel.input~=nil end,function() if wheel.input then wheel.drawInput() else wheel.draw() end end)
radialFrame.HideCursor=false;radialFrame.LockPlayer=true
function ui.openWheelSettings() ui.playerSubtab=1;activeTab[0]=8;open[0]=true end
function ui.wheelSettings()
 ui.heading('Круг взаимодействия')
 ui.wrapped('Удерживай ПКМ, наведи прицел на игрока и нажми '..ui.key(cfg.wheel.key)..'. Наведи курсор на сектор и отпусти ПКМ — действие сработает. Цель фиксируется до закрытия меню.',ui.muted)
 if imgui.Checkbox('Круговое меню включено',wheel.enabled) then cfg.wheel.enabled=wheel.enabled[0];saveConfig() end
 if ui.m3.button((capture.kind=='wheel' and 'Нажми новую клавишу…' or ('Клавиша: '..ui.key(cfg.wheel.key)))..'##wheel_key',imgui.ImVec2(-1,34)) then capture={kind='wheel',index=0} end
 if imgui.SliderInt('Дистанция, м',wheel.distance,3,15) then cfg.wheel.distance=wheel.distance[0];saveConfig() end
 imgui.Separator();ui.small('Список формы и служебный режим находятся в «Моя организация → Форма».')
 if org.id~=0 and ui.m3.button(fa.ICON_FA_TSHIRT..'  Настроить форму')then activeTab[0]=9;suite.organizationChoice=1 end
 ui.small('Гражданские действия: /pay, /pass, /medcard, /license, /carpass. Фракционные используют тексты из «Моя организация», даже если авто-РП для ручного ввода выключено.')
end
function ui.players()ui.wheelSettings()end
local beforeWheelMessage=sampev.onServerMessage
function sampev.onServerMessage(color,text)
 local t=lowerUtf8(utf8FromGame(text or ''))
 if t:find('вы надели форму',1,true) or t:find('вы переоделись в служебную форму',1,true) then org.onDuty=true;org.dutyModel=wheel.model()
 elseif t:find('вы сняли форму',1,true) or t:find('вы переоделись в гражданскую одежду',1,true) then org.onDuty=false;org.dutyModel=wheel.model() end
 if beforeWheelMessage then return beforeWheelMessage(color,text) end
end

wheel.frame=radialFrame
ui.hasTargetInteraction=function() return wheel.visible or wheel.input~=nil end
end
do
-- Дополнительные модули NOVA. Учётные данные входа не входят в профили.
suite.path=getWorkingDirectory()..'\\config\\nova_suite.json'
suite.buffers={};suite.serial=0;suite.searchOpen=false;suite.consumed=false;suite.task=nil;suite.lastCommands={}
function suite.id(prefix) suite.serial=math.max(suite.serial,suite.data and tonumber(suite.data.serial) or 0)+1;if suite.data then suite.data.serial=suite.serial end;return (prefix or 'n')..os.time()..'_'..suite.serial end
function suite.copy(value)
 if type(value)~='table' then return value end
 local out={};for key,item in pairs(value) do out[key]=suite.copy(item) end;return out
end
function suite.short(text,count)
 text=tostring(text or '')
 local out={};local n=0
 for c in (text or ''):gmatch('[%z\1-\127\194-\244][\128-\191]*') do n=n+1;if n>count then return table.concat(out)..'…' end;out[#out+1]=c end
 return table.concat(out)
end
function suite.save()
 if not suite.data then return false end
 local ok,json=pcall(encodeJson,suite.data);if not ok then return false end
 local f=io.open(suite.path..'.tmp','wb');if not f then return false end
 local written=f:write(json);f:close();if not written then return false end
 os.remove(suite.path..'.bak')
 local old=io.open(suite.path,'rb');if old then old:close();if not os.rename(suite.path,suite.path..'.bak') then return false end end
 if not os.rename(suite.path..'.tmp',suite.path) then os.rename(suite.path..'.bak',suite.path);return false end
 suite.dirtyAt=nil;return true
end
function suite.dirty() suite.dirtyAt=os.clock()+.8;suite.indexDirty=true end
function suite.buffer(key,value,size)
 if not suite.buffers[key] then suite.buffers[key]=new.char[size or 256](value or '') end
 return suite.buffers[key]
end
function suite.read()
 for _,path in ipairs({suite.path,suite.path..'.bak'}) do
  local f=io.open(path,'rb');if f then local raw=f:read('*a');f:close();local ok,value=pcall(decodeJson,raw);if ok and type(value)=='table' then return value end end
 end
 return {}
end
suite.data=suite.read()
for _,key in ipairs({'layouts','bookmarks','profiles','profileLinks','scenarios','phrases','journal','chat','hud'}) do if type(suite.data[key])~='table' then suite.data[key]={} end end
suite.data.chat.enabled=suite.data.chat.enabled~=false
if suite.data.chat.mention==nil then suite.data.chat.mention=true end
if suite.data.chat.radio==nil then suite.data.chat.radio=true end
suite.data.chat.keywords=suite.data.chat.keywords or 'срочно,подкрепление,нужна помощь'
suite.data.chat.markers=suite.data.chat.markers or '[r],[d],[ir],рация'
suite.data.chat.color=suite.data.chat.color or {.69,.61,1}
suite.data.hud.enabled=suite.data.hud.enabled~=false
suite.data.hud.alpha=tonumber(suite.data.hud.alpha) or .9
for _,key in ipairs({'organization','scenario','shift','timers'}) do if suite.data.hud[key]==nil then suite.data.hud[key]=true end end
if #suite.data.scenarios==0 and not suite.data.initialized then
 suite.data.scenarios={
  {id='inspect',title='Обыск с оформлением',kind='police',nearby=true,stopOnError=true,steps={{id='i1',kind='chat',text='/me надел перчатки и подготовил бланк описи',delay=1400},{id='i2',kind='chat',text='/do Бланк и пакет для изымаемых предметов подготовлены.',delay=1400},{id='i3',kind='command',text='/frisk {id}',delay=1600}}},
  {id='escort',title='Задержание и сопровождение',kind='police',nearby=true,stopOnError=true,steps={{id='e1',kind='chat',text='/me достал наручники и подвёл браслеты к запястьям задержанного',delay=1400},{id='e2',kind='command',text='/cuff {id}',delay=1600},{id='e3',kind='chat',text='/me встал сбоку от задержанного, контролируя его движение',delay=1400},{id='e4',kind='command',text='/convoy {id}',delay=1400}}},
  {id='medical',title='Подготовка к медицинскому осмотру',kind='medic',nearby=true,stopOnError=true,steps={{id='m1',kind='chat',text='/me обработал руки антисептиком и надел перчатки',delay=1400},{id='m2',kind='chat',text='/do Медицинские принадлежности находятся в раскрытой сумке.',delay=1400},{id='m3',kind='chat',text='/me подготовил бланк для записи результатов осмотра',delay=1400}}}
 }
end
if #suite.data.phrases==0 and not suite.data.initialized then suite.data.phrases={{id='hello',title='Представиться',text='Здравствуйте, {name}. Меня зовут {me}.',kind='all'},{id='radio',title='На связи',text='/r {me} на связи. Готов к работе.',kind='all'}} end
suite.data.initialized=true
for _,scenario in ipairs(suite.data.scenarios) do scenario.steps=scenario.steps or {};for _,step in ipairs(scenario.steps) do step.id=step.id or suite.id('step') end end
function suite.account()
 if sampGetGamestate()~=3 then return suite.lastAccount or 'offline' end
 local ok,id=sampGetPlayerIdByCharHandle(PLAYER_PED);if not ok then return suite.lastAccount or 'offline' end
 local ip,port=sampGetCurrentServerAddress();suite.lastAccount=tostring(ip)..':'..tostring(port)..'/'..utf8FromGame(sampGetPlayerNickname(id));return suite.lastAccount
end
function suite.selfName()
 local ok,id=sampGetPlayerIdByCharHandle(PLAYER_PED)
 return ok and utf8FromGame(sampGetPlayerNickname(id)):gsub('_',' ') or 'Персонаж'
end
function suite.target(id)
 id=tonumber(id);if not id or id<0 or id>1004 or not sampIsPlayerConnected(id) then return nil end
 local ok,selfId=sampGetPlayerIdByCharHandle(PLAYER_PED);if ok and id==selfId then return nil end
 return {id=id,nickname=sampGetPlayerNickname(id),epoch=org.epoch,org=org.id}
end
function suite.targetValid(target,nearby)
 if not target or sampGetGamestate()~=3 or target.epoch~=org.epoch or not sampIsPlayerConnected(target.id) or sampGetPlayerNickname(target.id)~=target.nickname then return false end
 return not nearby or wheel.valid(target,false)
end
function suite.context(target,value)
 return {id=target and tostring(target.id) or nil,name=target and utf8FromGame(target.nickname):gsub('_',' ') or nil,nick=target and utf8FromGame(target.nickname) or nil,me=suite.selfName(),org=orgNames[org.id] or 'Гражданский',rank=tostring(org.rank),time=os.date('%H:%M'),date=os.date('%d.%m.%Y'),value=value,amount=value}
end
function suite.expand(text,context)
 local missing
 local result=(text or ''):gsub('{([%w_]+)}',function(key)
  if key:match('^%x%x%x%x%x%x$') then return '{'..key..'}' end
  if context[key]==nil then missing=key;return '{'..key..'}' end
  return tostring(context[key])
 end)
 if missing then return nil,'Не заполнено поле {'..missing..'}' end
 return result
end
function suite.sensitive(text)
 local cmd=lowerUtf8((text or ''):match('^/(%S+)') or '')
 return cmd:find('login',1,true) or cmd:find('password',1,true) or cmd:find('changepass',1,true) or cmd=='register' or cmd=='pin' or cmd=='auth'
end
function suite.allowedText(text)
 if not text or not text:find('%S') or text:find('[\r\n%z]') then return false,'Нужна одна непустая строка' end
 if suite.sensitive(text) then return false,'Эта команда не поддерживается в сценариях и шаблонах' end
 local ok,encoded=pcall(function() return cp1251:decode(text) end)
 if not ok or #encoded>128 then return false,'Сократи строку до 128 игровых символов' end
 return true,encoded
end
function suite.log(kind,text,category)
 local shift=suite.data.journal.active;if not shift then return end
 shift.events=shift.events or {};shift.events[#shift.events+1]={at=os.time(),kind=kind,text=suite.short(text,500),category=category or ''}
 if #shift.events>2000 then table.remove(shift.events,1);shift.dropped=(shift.dropped or 0)+1 end
 suite.dirty()
end
function suite.commandSent(raw,source)
 local text=utf8FromGame(raw or '');local cmd=text:match('^/(%w+)');if not cmd or cmd=='me' or cmd=='do' or cmd=='todo' or suite.sensitive(text) then return end
 local allowed=cmd=='pay' or cmd=='pass' or cmd=='medcard' or cmd=='license' or cmd=='carpass' or (' '..leadership.commands..' '):find(' '..cmd..' ',1,true)
 for _,list in pairs(factionSets) do if (' '..list..' '):find(' '..cmd..' ',1,true) then allowed=true;break end end
 if not allowed then return end
 if os.clock()-(suite.lastCommands[text] or -10)<.3 then return end
 suite.lastCommands[text]=os.clock()
 if cmd=='r' or cmd=='rb' or cmd=='d' or cmd=='db' or cmd=='ir' or cmd=='irb' or cmd=='f' or cmd=='fb' then text='/'..cmd..' — сообщение в канал' end
 suite.log('sent',text,source or 'команда')
end
function suite.send(text,source)
 local ok,encoded=suite.allowedText(text);if not ok then return false,encoded end
 if sampGetGamestate()~=3 then return false,'Сначала подключись к серверу' end
 suite.sending=true;local old=rpBypass;rpBypass=true;local sent=pcall(sampSendChat,encoded);rpBypass=old;suite.sending=false
 if not sent then return false,'Не удалось отправить строку' end
 suite.commandSent(encoded,source);return true
end
function suite.startShift()
 if suite.data.journal.active then return end
 suite.data.journal.active={id=suite.id('shift'),account=suite.account(),organization=orgNames[org.id],started=os.time(),events={}}
 suite.journalSelected=0;suite.dirty();toast('Смена начата')
end
function suite.endShift()
 local shift=suite.data.journal.active;if not shift then return end
 shift.finished=os.time();suite.data.journal.history=suite.data.journal.history or {};table.insert(suite.data.journal.history,1,shift)
 while #suite.data.journal.history>30 do table.remove(suite.data.journal.history) end
 suite.data.journal.active=nil;suite.journalSelected=1;suite.dirty();toast('Смена завершена')
end
function suite.report(shift)
 if not shift then return end
 local folder=getWorkingDirectory()..'\\config\\nova_reports';pcall(createDirectory,folder)
 local path=folder..'\\shift_'..os.date('%Y%m%d_%H%M%S')..'.txt'
 local f=io.open(path,'wb');if not f then toast('Не удалось сохранить отчёт');return end
 f:write('FLIN NOVA — журнал смены\n',shift.account or '', '\nОрганизация: ',shift.organization or '', '\nНачало: ',os.date('%d.%m.%Y %H:%M',shift.started),'\nДлительность: ',ui.duration((shift.finished or os.time())-shift.started),'\n\n')
 for _,event in ipairs(shift.events or {}) do f:write(os.date('%H:%M:%S',event.at),' [',event.kind,'] ',event.text,'\n') end
 f:close();toast('Отчёт сохранён в moonloader/config/nova_reports')
end
function suite.cancelTask(reason)
 if suite.task then suite.task.cancelled=true;suite.task.reason=reason or 'Отменено пользователем' end
end
function suite.runScenario(scenario,target)
 if suite.task or org.busy then toast('Сначала заверши текущую отыгровку');return end
 if sampGetGamestate()~=3 then toast('Сначала подключись к серверу');return end
 if scenario.kind and scenario.kind~='all' and scenario.kind~=(orgTypes[org.id] or 'civil') then toast('Сценарий предназначен для другой организации');return end
 if #scenario.steps==0 then toast('В сценарии нет шагов');return end
 local needsTarget=false;local prepared={};local context=suite.context(target)
 for _,step in ipairs(scenario.steps) do
  if step.kind~='chat' and step.kind~='command' and step.kind~='wait' and step.kind~='await' then toast('Неизвестный тип шага');return end
  if step.kind=='await' and not (step.text or ''):find('%S') then toast('Укажи текст ожидаемого ответа сервера');return end
  if (step.text or ''):find('{id}',1,true) or (step.text or ''):find('{name}',1,true) or (step.text or ''):find('{nick}',1,true) then needsTarget=true end
  local text,errorText=suite.expand(step.text,context)
  if not text then toast(errorText);return end
  if step.kind=='chat' or step.kind=='command' then local ok,why=suite.allowedText(text);if not ok then toast(why);return end;if step.kind=='command' and not text:match('^/[%w_]+') then toast('Шаг команды должен начинаться с /');return end end
  prepared[#prepared+1]={kind=step.kind,text=text,delay=math.max(750,math.min(30000,tonumber(step.delay) or 1400))}
 end
 if needsTarget and not suite.targetValid(target,scenario.nearby~=false) then toast('Выбери доступного игрока для сценария');return end
 local task={title=scenario.title,index=0,total=#prepared,epoch=org.epoch,account=suite.account(),target=target,nearby=scenario.nearby~=false,needsTarget=needsTarget,stopOnError=scenario.stopOnError~=false}
 suite.task=task;org.busy=true;suite.log('scenario','Начат: '..scenario.title)
 suite.spawn(function()
  local function valid() return not task.cancelled and org.epoch==task.epoch and sampGetGamestate()==3 and suite.account()==task.account and (not task.needsTarget or suite.targetValid(task.target,task.nearby)) end
  for i,step in ipairs(prepared) do
   if not valid() then task.reason=task.reason or 'Изменились цель, организация или подключение';break end
   task.index=i;task.step=step.kind
   if step.kind=='chat' or step.kind=='command' then
    local sent,why=suite.send(step.text,'сценарий');if not sent then task.reason=why;break end
    if step.kind=='command' then task.lastCommandAt=os.clock() end
   end
   local untilAt=os.clock()+step.delay/1000
   if step.kind=='await' then task.expected=lowerUtf8(step.text);task.matched=false end
   while os.clock()<untilAt and valid() do if step.kind=='await' and task.matched then break end;wait(50) end
   if step.kind=='await' then task.expected=nil;if not task.matched then task.reason='Не получен ожидаемый ответ сервера';break end end
  end
  local done=not task.reason and not task.cancelled and valid()
  suite.log('scenario',(done and 'Завершён: ' or 'Остановлен: ')..task.title..(task.reason and (' · '..task.reason) or ''))
  if suite.task==task then suite.task=nil end
  if org.epoch==task.epoch then org.busy=false end
  toast(done and 'Сценарий завершён' or (task.reason or 'Сценарий остановлен'))
 end, 'scenario')
end
function suite.sendPhrase(phrase,target,insert)
 local text,why=suite.expand(phrase.text,suite.context(target));if not text then toast(why);return end
 local needs=(phrase.text or ''):find('{id}',1,true) or (phrase.text or ''):find('{name}',1,true) or (phrase.text or ''):find('{nick}',1,true)
 if needs and not suite.targetValid(target,false) then toast('Выбери подключённого игрока');return end
 if phrase.kind and phrase.kind~='all' and phrase.kind~=(orgTypes[org.id] or 'civil') then toast('Шаблон предназначен для другой организации');return end
 local ok,errorText=suite.allowedText(text);if not ok then toast(errorText);return end
 if insert then prepareChat(text);return end
 if os.clock()-(suite.lastPhraseAt or -10)<1.2 then return end
 suite.lastPhraseAt=os.clock();local sent,errorText=suite.send(text,'фраза');if not sent then toast(errorText) else toast('Фраза отправлена') end
end

-- Снимки профилей содержат только настройки интерфейса и действий.
function suite.snapshot()
 return {binds=suite.copy(cfg.binds),roleplay=suite.copy(cfg.roleplay),wheel=suite.copy(cfg.wheel),theme={r=accent[0],g=accent[1],b=accent[2],alpha=alpha[0]},layouts=suite.copy(suite.data.layouts),phrases=suite.copy(suite.data.phrases),scenarios=suite.copy(suite.data.scenarios)}
end
function suite.applyProfile(profile)
 if not profile or type(profile.settings)~='table' then return false end
 if org.busy or suite.task or wheel.visible or wheel.input then toast('Заверши текущее действие перед сменой профиля');return false end
 local s=profile.settings
 for i=1,8 do local alias=cfg.binds['alias'..i];if alias and alias~='' and type(sampUnregisterChatCommand)=='function' then pcall(sampUnregisterChatCommand,alias) end end
 for _,key in ipairs({'binds','roleplay','wheel'}) do if type(s[key])=='table' then cfg[key]=suite.copy(s[key]) end end
 for i=1,8 do
  local alias=cfg.binds['alias'..i] or ''
  if alias==cfg.main.open_cmd or alias=='rec' or alias=='flinrc' or alias=='ctime' then cfg.binds['alias'..i]='' end
  ffi.fill(bindBuffers[i].alias,ffi.sizeof(bindBuffers[i].alias));ffi.copy(bindBuffers[i].alias,tostring(cfg.binds['alias'..i] or ''):sub(1,30))
  ffi.fill(bindBuffers[i].command,ffi.sizeof(bindBuffers[i].command));ffi.copy(bindBuffers[i].command,tostring(cfg.binds['command'..i] or ''):sub(1,126))
  ffi.fill(bindTitles[i],ffi.sizeof(bindTitles[i]));local title=suite.short(cfg.binds['title'..i] or '',14);ffi.copy(bindTitles[i],title)
  bindEnabled[i][0]=cfg.binds['enabled'..i]~=false
 end
 rpBuffers={};rpEnabled[0]=cfg.roleplay.enabled==true;rpDelay[0]=tonumber(cfg.roleplay.delay) or 1400
 wheel.enabled[0]=cfg.wheel.enabled~=false;wheel.distance[0]=tonumber(cfg.wheel.distance) or 6;wheel.mode[0]=tonumber(cfg.wheel['mode_'..org.id]) or 0;wheel.skinKind=nil
 if s.theme then accent[0]=s.theme.r or .69;accent[1]=s.theme.g or .61;accent[2]=s.theme.b or 1;alpha[0]=s.theme.alpha or .97;cfg.main.accent_r=accent[0];cfg.main.accent_g=accent[1];cfg.main.accent_b=accent[2];cfg.main.alpha=alpha[0];style() end
 for _,key in ipairs({'layouts','phrases','scenarios'}) do if type(s[key])=='table' then suite.data[key]=suite.copy(s[key]) end end
 suite.buffers={};suite.data.activeProfile=profile.id;suite.data.profileAccount=suite.account();suite.data.profileOrganization=org.id
 saveConfig();registerBindCommands();suite.dirty();toast('Профиль: '..profile.title);return true
end
function suite.profileById(id) for _,p in ipairs(suite.data.profiles) do if p.id==id then return p end end end
function suite.profileKey() return suite.account()..'#'..org.id end
function suite.layoutKey(page) return page=='civil' and 'civil' or 'org_'..org.id end
function suite.defaultLayout(page)
 local result={}
 if page=='civil' then
  for _,a in ipairs(wheel.civil) do result[#result+1]={id=suite.id('sector'),title=a.title:gsub('\n',' '),template='/'..a.cmd..' {id}'..(a.input and ' {value}' or ''),input=a.input or 'none',enabled=true,rank=0,cmd=a.cmd} end
 else
  for _,a in ipairs(wheel.faction[orgTypes[org.id]] or {}) do result[#result+1]={id=suite.id('sector'),title=a[1]:gsub('\n',' '),template='/'..a[2]..' {id}'..(a[3] and ' {value}' or ''),input=a[3] or 'none',enabled=true,rank=0,cmd=a[2]} end
 end
 return result
end
function suite.layout(page)
 local key=suite.layoutKey(page)
 if not suite.data.layouts[key] then suite.data.layouts[key]=suite.defaultLayout(page);suite.dirty() end
 return suite.data.layouts[key]
end
suite.oldEligible=wheel.eligible
function wheel.eligible()
 return org.id~=0 and wheel.inUniform() and (wheel.faction[orgTypes[org.id]]~=nil or suite.data.layouts[suite.layoutKey('org')]~=nil)
end
function wheel.setPage(page)
 wheel.page=page=='org' and wheel.eligible() and 'org' or 'civil';wheel.actions={};wheel.geometry={}
 local limit=wheel.page=='org' and 7 or 8
 for _,a in ipairs(suite.layout(wheel.page)) do
  local cmd=(a.template or ''):match('^/(%w+)') or a.cmd or ''
  local leadershipCommand=(' '..leadership.commands..' '):find(' '..cmd..' ',1,true) or cmd=='fstats'
  local minrank=math.max(tonumber(a.rank) or 0,leadershipCommand and 9 or 0)
  if a.enabled~=false and (wheel.page=='civil' or org.rank>=minrank) and #wheel.actions<limit then
   wheel.actions[#wheel.actions+1]={title=a.title,cmd=cmd,template=a.template,input=a.input~='none' and a.input or nil,faction=wheel.page=='org',icon=wheel.iconFor(a),iconKey=a.iconKey}
  end
 end
 if wheel.page=='org' then wheel.actions[#wheel.actions+1]={title='Гражданские\nдействия',switch='civil',icon=fa.ICON_FA_ID_CARD} end
end
function suite.wheelCommand(action,target,value)
 local command,why=suite.expand(action.template or ('/'..action.cmd..' {id}'..(action.input and ' {value}' or '')),suite.context(target,value or ''))
 if not command then return nil,why end
 local ok,errorText=suite.allowedText(command);if not ok then return nil,errorText end
 if not command:match('^/[%w_]+') then return nil,'В секторе должна быть команда с /' end
 local cmd=command:match('^/(%w+)'):lower()
 if not action.faction then
  local factionOnly=(' '..leadership.commands..' '):find(' '..cmd..' ',1,true)
  for _,list in pairs(factionSets) do if (' '..list..' '):find(' '..cmd..' ',1,true) then factionOnly=true;break end end
  if factionOnly then return nil,'Команду организации добавь в служебный набор секторов' end
 end
 return command
end
function suite.openRule(url,paragraph)
 for i,item in ipairs(rules.items) do if item.url==url then
  if not ui.documentVisible(item) then toast('Этот документ относится к другой организации');return false end
  rules.selected=i;ui.m3.go(14);open[0]=true;ffi.fill(rulesSearch,ffi.sizeof(rulesSearch));ruleOrganization='Все организации';documentTypeFilter=0;ruleQueryPrevious='\0';ruleOnlyMatches[0]=false;ruleReaderKey='';suite.jumpParagraph=paragraph;suite.jumpUrl=url;suite.data.lastRule={url=url,paragraph=paragraph};suite.dirty();return true
 end end
 toast('Документ ещё не загружен. Обнови библиотеку правил.');return false
end
function suite.bookmarkFor(url,text) for _,b in ipairs(suite.data.bookmarks) do if b.url==url and b.text==text then return b end end end
function suite.ruleParagraph(item,text)
 suite.ruleNumber=(suite.ruleNumber or 0)+1
 imgui.PushIDStr('paragraph_'..suite.ruleNumber)
 local bookmark=suite.bookmarkFor(item.url,text)
 if ui.m3.smallButton((bookmark and fa.ICON_FA_BOOKMARK or fa.ICON_FA_STAR)..'##bookmark') then
  if not bookmark then bookmark={id=suite.id('bookmark'),url=item.url,title=item.title,text=text,note='',at=os.time()};suite.data.bookmarks[#suite.data.bookmarks+1]=bookmark;suite.dirty();toast('Пункт добавлен в закладки')
  else activeTab[0]=11;workspaceChoice=1;suite.selectedBookmark=bookmark.id end
 end
 if imgui.IsItemHovered() then imgui.SetTooltip(bookmark and 'Открыть заметку к пункту' or 'Сохранить этот пункт') end
 imgui.SameLine();imgui.BeginGroup();ui.wrapped(text,ui.text);imgui.EndGroup();imgui.Spacing()
 if suite.jumpUrl==item.url and suite.jumpParagraph and (text==suite.jumpParagraph or text:find(suite.jumpParagraph:sub(1,120),1,true)) then
  imgui.SetScrollHereY(.12);suite.didRuleJump=true;suite.jumpParagraph=nil;suite.jumpUrl=nil
 end
 imgui.PopID()
end
function suite.rememberRule(item)
 if not suite.data.lastRule or suite.data.lastRule.url~=item.url then suite.data.lastRule={url=item.url};suite.dirty() end
end
function suite.chatMatches(text)
 local c=suite.data.chat;if not c.enabled then return false end
 local t=lowerUtf8(text:gsub('{%x%x%x%x%x%x}',''))
 if c.mention and sampGetGamestate()==3 then
  local ok,id=sampGetPlayerIdByCharHandle(PLAYER_PED)
  if ok then local nick=lowerUtf8(utf8FromGame(sampGetPlayerNickname(id)));if t:find(nick,1,true) or t:find(nick:gsub('_',' '),1,true) then return true end end
 end
 local function matches(list) for token in (list or ''):gmatch('[^,;\n]+') do token=lowerUtf8(token:match('^%s*(.-)%s*$'));if token~='' and t:find(token,1,true) then return true end end end
 if c.radio and matches(c.markers) then return true end
 return matches(c.keywords) or false
end
suite.oldServerMessage=sampev.onServerMessage
function sampev.onServerMessage(color,raw)
 local previous;if suite.oldServerMessage then previous=suite.oldServerMessage(color,raw) end
 if previous==false then return false end
 if type(previous)=='table' then color,raw=previous[1] or color,previous[2] or raw end
 local text=utf8FromGame(raw or '');local plain=text:gsub('{%x%x%x%x%x%x}','');local t=lowerUtf8(plain)
 if suite.task then
  local task=suite.task
  if task.expected and t:find(task.expected,1,true) then task.matched=true end
  if task.stopOnError and task.lastCommandAt and os.clock()-task.lastCommandAt<3 and (t:find('[ошибка]',1,true) or t:find('недостаточно прав',1,true) or t:find('игрок не найден',1,true) or t:find('неизвестная команда',1,true)) then suite.cancelTask('Сервер отклонил действие') end
 end
 if t:find('[успешно]',1,true) or t:find('вы надели наручники',1,true) or t:find('вы вылечили',1,true) or t:find('вы передали',1,true) then suite.log('server',plain,'сообщение сервера') end
 if suite.chatMatches(text) then
  if suite.data.chat.sound and os.clock()-(suite.lastSound or -10)>3 then suite.lastSound=os.clock();pcall(addOneOffSound,0,0,0,1136) end
  local c=suite.data.chat.color;local r=math.floor(math.max(0,math.min(1,c[1]))*255);local g=math.floor(math.max(0,math.min(1,c[2]))*255);local b=math.floor(math.max(0,math.min(1,c[3]))*255)
  return {r*16777216+g*65536+b*256+255,cp1251:decode(string.format('{%02X%02X%02X}',r,g,b)..plain)}
 end
 return previous
end
suite.oldSendCommand=sampev.onSendCommand
function sampev.onSendCommand(text)
 local result;if suite.oldSendCommand then result=suite.oldSendCommand(text) end
 if result==false then return false end
 if not suite.sending and not rpBypass then suite.commandSent(type(result)=='table' and result[1] or text,'чат') end
 return result
end
function suite.find(query)
 local q=lowerUtf8(query or ''):match('^%s*(.-)%s*$');local out={}
 if q=='' then return out end
 local function add(title,subtitle,kind,data,body)
  if #out<60 and lowerUtf8(title..' '..(subtitle or '')..' '..(body or '')):find(q,1,true) then out[#out+1]={title=title,subtitle=subtitle,kind=kind,data=data} end
 end
 for _,c in ipairs(commands) do add(c.n,c.d,'command',c,categories[(tonumber(c.c) or 0)+1] or '') end
 if org.id~=0 then for cmd in ((factionSets[orgTypes[org.id]] or '')..(org.rank>=9 and (' '..leadership.commands) or '')):gmatch('%S+') do add('/'..cmd,'Моя организация','faction',cmd,rpText(cmd)) end end
 for _,s in ipairs(suite.data.scenarios) do local text='';for _,step in ipairs(s.steps) do text=text..' '..(step.text or '') end;add(s.title,'РП-сценарий','scenario',s.id,text) end
 for _,p in ipairs(suite.data.phrases) do add(p.title,'Быстрая фраза','phrase',p.id,p.text) end
 for _,p in ipairs(suite.data.profiles) do add(p.title,'Профиль','profile',p.id) end
 for _,b in ipairs(suite.data.bookmarks) do if ui.documentVisible({title=b.title,url=b.url}) then add(b.title,'Закладка','bookmark',b,b.text..' '..(b.note or '')) end end
 for _,r in ipairs(rules.items) do if ui.documentVisible(r) then
  local paragraph;for _,block in ipairs(ruleBlocks(r.text or '')) do if lowerUtf8(block.text):find(q,1,true) then paragraph=block.text;break end end
  add(r.title,paragraph and suite.short(paragraph,110) or 'Правила и FAQ','rule',{url=r.url,text=paragraph},paragraph)
 end end
 for _,s in ipairs({{'Внешний вид, тема, цвет',4},{'Вход, автологин, реконнект',5},{'Организация, ранг, авто-РП',10},{'Круговое меню, сектора, форма',8},{'Часы CTime, шрифт',6},{'Профили, чат, HUD',13},{'Журнал смены',11,4},{'Напоминания, таймеры',11,3},{'Заметки, задачи',11,2}}) do add(s[1],'Настройки и инструменты','page',s) end
 if lowerUtf8(str(notes)):find(q,1,true) then add('Личные заметки','Совпадение в заметках','page',{'',11,2},str(notes)) end
 return out
end
function suite.route(result)
 suite.searchOpen=false;open[0]=true
 if result.kind=='command' then activeTab[0]=12;informationChoice=1;ffi.fill(search,ffi.sizeof(search));ffi.copy(search,suite.short(result.data.n,30))
 elseif result.kind=='faction' then activeTab[0]=9;suite.organizationChoice=0
 elseif result.kind=='scenario' then activeTab[0]=2;suite.actionChoice=2;suite.scenarioSelected=result.data
 elseif result.kind=='phrase' then activeTab[0]=2;suite.actionChoice=1;suite.phraseSelected=result.data
 elseif result.kind=='profile' then activeTab[0]=13;suite.settingsChoice=0;suite.profileSelected=result.data
 elseif result.kind=='bookmark' then suite.openRule(result.data.url,result.data.text)
 elseif result.kind=='rule' then suite.openRule(result.data.url,result.data.text)
 elseif result.kind=='page' then activeTab[0]=result.data[2];if activeTab[0]==13 then suite.settingsChoice=-1 elseif activeTab[0]==8 then suite.wheelChoice=0;ui.m3.iconPicker=nil end;if result.data[3] then workspaceChoice=result.data[3] end end
end
function suite.openSearch()
 if wheel.visible or wheel.input or ctimeMoveMode or suite.hudMoving or capture.kind~='' then return end
 suite.searchReturn=open[0];open[0]=false;suite.searchOpen=true;suite.searchFocus=true
end
function suite.toggleMenu()
 suite.searchOpen=false
 if wheel.visible or wheel.input then wheel.close() end
 if suite.hudMoving then suite.hudMoving=false;suite.dirty() end
 open[0]=not open[0]
end
suite.oldInteraction=ui.hasTargetInteraction
ui.hasTargetInteraction=function() return suite.searchOpen or suite.hudMoving or suite.task~=nil or suite.oldInteraction() end
function suite.tick()
 suite.consumed=false
 suite.hudFrame.HideCursor=not suite.hudMoving;suite.hudFrame.LockPlayer=suite.hudMoving==true
 if suite.searchOpen and (wasKeyPressed(0x1B) or wasKeyPressed(cfg.main.open_key)) then suite.searchOpen=false;open[0]=suite.searchReturn;suite.consumed=true end
 if not suite.consumed and not suite.searchOpen and not sampIsChatInputActive() and not sampIsDialogActive() and isKeyDown(0x11) and wasKeyPressed(0x4B) then suite.openSearch();suite.consumed=true end
 if suite.hudMoving and wasKeyPressed(0x1B) then suite.stats.finish(false);suite.consumed=true end
 if not suite.consumed and ui.m3 and ui.m3.handleEscape and ui.m3.handleEscape() then suite.consumed=true end
 if not suite.consumed and suite.task and wasKeyPressed(0x1B) and not sampIsChatInputActive() and not sampIsDialogActive() then suite.cancelTask();suite.consumed=true end
 if suite.dirtyAt and os.clock()>=suite.dirtyAt then if not suite.save() then suite.dirtyAt=os.clock()+10 end end
 if os.clock()-(suite.lastTick or -10)<1 then return end;suite.lastTick=os.clock()
 if sampGetGamestate()==3 then
  if suite.lastOrg~=nil and suite.lastOrg~=org.id then suite.log('system','Организация изменена: '..(orgNames[org.id] or 'Гражданский')) end;suite.lastOrg=org.id
  local key=suite.profileKey()
  if suite.data.autoProfiles and suite.appliedKey~=key and not org.busy and not suite.searchOpen and not wheel.visible and not wheel.input and not open[0] then
   local p=suite.profileById(suite.data.profileLinks[key]);if not p or suite.applyProfile(p) then suite.appliedKey=key end
  end
  local active=suite.data.journal.active
  if active and active.account~=suite.account() then suite.log('system','Смена завершена при смене персонажа');suite.endShift() end
 end
end

suite.kindLabels={all='Любая организация',civil='Гражданские',police='Полиция / МЮ',fbi='МЮ: расследования',medic='Минздрав',army='Нацгвардия',government='Правительство',news='СМИ',prison='Тюрьма',school='Автошкола',mafia='Мафия',gang='Банда',bikers='Байкеры'}
suite.kindOrder={'all','civil','police','fbi','medic','army','government','news','prison','school','mafia','gang','bikers'}
function suite.toggle(label,data,key)
 local value=new.bool(data[key]==true)
 if imgui.Checkbox(label,value) then data[key]=value[0];suite.dirty();return true end
end
function suite.input(key,label,data,field,size,multiline)
 if label~='' then ui.small(label) end
 local buf=suite.buffer(key,data[field],size or 256);imgui.SetNextItemWidth(-1)
 local changed
 if multiline then changed=imgui.InputTextMultiline('##'..key,buf,size or 256,imgui.ImVec2(-1,multiline)) else changed=imgui.InputText('##'..key,buf,size or 256) end
 if changed then data[field]=str(buf);suite.dirty() end
 return changed
end
function suite.choose(label,current,entries)
 local selected=current;imgui.SetNextItemWidth(-1)
 if imgui.BeginCombo(label,entries[current] or tostring(current)) then
  for _,key in ipairs(entries.order or suite.kindOrder) do if entries[key] and imgui.Selectable(entries[key],current==key) then selected=key end end
  imgui.EndCombo()
 end
 return selected
end
function suite.kindPicker(data)
 ui.small('Доступно для');local value=suite.choose('##organization_kind',data.kind or 'all',suite.kindLabels)
 if value~=data.kind then data.kind=value;suite.dirty() end
end
function suite.targetPicker()
 suite.targetInput=suite.targetInput or new.int(-1)
 ui.small('Цель: ID игрока (−1 — без цели)');imgui.SetNextItemWidth(math.max(80,imgui.GetContentRegionAvail().x-145));imgui.InputInt('##suite_target',suite.targetInput,0,0)
 imgui.SameLine()
 if ui.m3.button('Из прицела',imgui.ImVec2(132,30)) then
  local aimed,ped=getCharPlayerIsTargeting(PLAYER_HANDLE);local found,id=false,nil
  if aimed then found,id=sampGetPlayerIdByCharHandle(ped) end
  if found then suite.targetInput[0]=id else toast('В прицеле нет игрока. Укажи ID вручную.') end
 end
 local target=suite.target(suite.targetInput[0]);ui.small(target and (utf8FromGame(target.nickname)..' · ID '..target.id) or 'Цель не выбрана')
 return target
end
function suite.byId(list,id) for i,item in ipairs(list) do if item.id==id then return item,i end end end
function suite.selectList(id,list,current)
 local selected=current
 for _,item in ipairs(list) do
  imgui.PushIDStr(id..tostring(item.id))
  if imgui.Selectable(suite.short(item.title or 'Без названия',23),item.id==current) then selected=item.id end
  imgui.PopID()
 end
 return selected
end
function suite.startPane(id)
 local width=imgui.GetContentRegionAvail().x;local left=math.max(150,math.min(230,width*.28))
 imgui.BeginChild(id..'_list',imgui.ImVec2(left,math.max(230,imgui.GetContentRegionAvail().y-10)),true)
end
function suite.nextPane(id)
 imgui.EndChild();imgui.SameLine();imgui.BeginChild(id..'_editor',imgui.ImVec2(0,math.max(230,imgui.GetContentRegionAvail().y-10)),true)
end
function suite.phrasesUi()
 suite.startPane('phrases')
 if ui.primary('+ Новая фраза',-1,32) then local p={id=suite.id('phrase'),title='Новая фраза',text='Здравствуйте, {name}.',kind='all'};suite.data.phrases[#suite.data.phrases+1]=p;suite.phraseSelected=p.id;suite.dirty() end
 imgui.Spacing();suite.phraseSelected=suite.selectList('phrase',suite.data.phrases,suite.phraseSelected or (suite.data.phrases[1] or {}).id)
 suite.nextPane('phrases');local p,index=suite.byId(suite.data.phrases,suite.phraseSelected)
 if p then
  suite.input(p.id..'_title','Название',p,'title',192);suite.kindPicker(p);suite.input(p.id..'_text','Текст сообщения или команда',p,'text',1024,95)
  ui.m3.tokensHelpButton('phrase')
  imgui.Spacing();local target=suite.targetPicker();local preview,why=suite.expand(p.text,suite.context(target))
  ui.small('Предпросмотр');ui.wrapped(preview or why,ui.text)
  if ui.primary('Вставить в чат',0,32) then suite.sendPhrase(p,target,true) end
  imgui.SameLine();if ui.m3.button('Отправить##phrase',imgui.ImVec2(0,32)) then suite.sendPhrase(p,target,false) end
  imgui.Spacing();imgui.Separator()
  if ui.m3.smallButton('Создать копию##phrase') then local copy=suite.copy(p);copy.id=suite.id('phrase');copy.title=copy.title..' (копия)';suite.data.phrases[#suite.data.phrases+1]=copy;suite.phraseSelected=copy.id;suite.dirty() end
  imgui.SameLine();if ui.m3.smallButton('Удалить##phrase') then table.remove(suite.data.phrases,index);suite.phraseSelected=nil;suite.dirty() end
 else ui.wrapped('Создай шаблон или выбери его слева.',ui.muted) end
 imgui.EndChild()
end
function suite.scenariosUi()
 suite.startPane('scenarios')
 if ui.primary('+ Новый сценарий',-1,32) then local s={id=suite.id('scenario'),title='Новый сценарий',kind='all',nearby=true,stopOnError=true,steps={}};suite.data.scenarios[#suite.data.scenarios+1]=s;suite.scenarioSelected=s.id;suite.dirty() end
 imgui.Spacing();suite.scenarioSelected=suite.selectList('scenario',suite.data.scenarios,suite.scenarioSelected or (suite.data.scenarios[1] or {}).id)
 suite.nextPane('scenarios');local s,index=suite.byId(suite.data.scenarios,suite.scenarioSelected)
 if s then
  suite.input(s.id..'_title','Название',s,'title',192);suite.kindPicker(s)
  suite.toggle('Проверять расстояние до цели',s,'nearby');suite.toggle('Остановить при ошибке сервера',s,'stopOnError')
  local target=suite.targetPicker()
  if suite.task then ui.wrapped(suite.task.title..' · шаг '..suite.task.index..'/'..suite.task.total,ui.accent());if ui.m3.button('Остановить сценарий') then suite.cancelTask() end
  elseif ui.primary(fa.ICON_FA_PLAY..'  Запустить',0,32) then suite.runScenario(s,target) end
  ui.small('Esc останавливает сценарий вне чата. Шаги отправляются последовательно, без повторной авто-РП.')
  imgui.Separator();ui.m3.tokensHelpButton('scenario')
  for i,step in ipairs(s.steps) do
   imgui.PushIDStr(step.id);ui.heading('Шаг '..i)
   local options={chat='Сообщение / RP',command='Системная команда',wait='Пауза',await='Ожидать текст сервера',order={'chat','command','wait','await'}}
   local value=suite.choose('##step_type',step.kind or 'chat',options);if value~=step.kind then step.kind=value;suite.dirty() end
   if step.kind~='wait' then suite.input(step.id..'_text',step.kind=='await' and 'Фрагмент ответа сервера' or 'Одна строка',step,'text',1024) end
   local delay=new.int(tonumber(step.delay) or 1400);ui.small(step.kind=='await' and 'Максимальное ожидание, мс' or 'Задержка после шага, мс');imgui.SetNextItemWidth(-1)
   if imgui.SliderInt('##step_delay',delay,750,30000) then step.delay=delay[0];suite.dirty() end
   if ui.m3.smallButton(fa.ICON_FA_ARROW_UP..'##up') and i>1 then s.steps[i],s.steps[i-1]=s.steps[i-1],s.steps[i];suite.dirty() end
   imgui.SameLine();if ui.m3.smallButton(fa.ICON_FA_ARROW_DOWN..'##down') and i<#s.steps then s.steps[i],s.steps[i+1]=s.steps[i+1],s.steps[i];suite.dirty() end
   imgui.SameLine();if ui.m3.smallButton('Удалить шаг') then table.remove(s.steps,i);suite.dirty();imgui.PopID();break end
   imgui.Separator();imgui.PopID()
  end
  if ui.m3.button('+ Добавить шаг',imgui.ImVec2(-1,32)) then s.steps[#s.steps+1]={id=suite.id('step'),kind='chat',text='/me ',delay=1400};suite.dirty() end
  if ui.m3.smallButton('Дублировать сценарий') then local copy=suite.copy(s);copy.id=suite.id('scenario');copy.title=copy.title..' (копия)';for _,step in ipairs(copy.steps) do step.id=suite.id('step') end;suite.data.scenarios[#suite.data.scenarios+1]=copy;suite.scenarioSelected=copy.id;suite.dirty() end
  imgui.SameLine();if ui.m3.smallButton('Удалить сценарий') then table.remove(suite.data.scenarios,index);suite.scenarioSelected=nil;suite.dirty() end
 else ui.wrapped('Выбери сценарий слева. Можно собрать свою процедуру из сообщений, команд и ожиданий.',ui.muted) end
 imgui.EndChild()
end
suite.oldBinds=ui.binds
function ui.binds()
 suite.actionChoice=hubTabs('actions',{fa.ICON_FA_KEYBOARD..'  Бинды',fa.ICON_FA_COMMENT..'  Фразы',fa.ICON_FA_LIST_OL..'  РП-сценарии'},suite.actionChoice or 0)
 if suite.actionChoice==0 then suite.oldBinds() elseif suite.actionChoice==1 then suite.phrasesUi() else suite.scenariosUi() end
end
function suite.bookmarksUi()
 if suite.data.lastRule and ui.m3.button('Продолжить чтение',imgui.ImVec2(0,32)) then suite.openRule(suite.data.lastRule.url,suite.data.lastRule.paragraph) end
 suite.startPane('bookmarks')
 if #suite.data.bookmarks==0 then ui.wrapped('Нажми звёздочку рядом с нужным пунктом правил.',ui.muted) end
 suite.selectedBookmark=suite.selectList('bookmark',suite.data.bookmarks,suite.selectedBookmark or (suite.data.bookmarks[1] or {}).id)
 suite.nextPane('bookmarks');local b,index=suite.byId(suite.data.bookmarks,suite.selectedBookmark)
 if b then
  ui.heading(b.title);ui.wrapped(b.text,ui.text);imgui.Spacing()
  suite.input(b.id..'_note','Личная заметка к пункту',b,'note',2048,100)
  if ui.primary('Открыть пункт в правилах',0,32) then suite.openRule(b.url,b.text) end
  imgui.SameLine();if ui.m3.button('Удалить закладку') then table.remove(suite.data.bookmarks,index);suite.selectedBookmark=nil;suite.dirty() end
 else ui.wrapped('Выбери сохранённый пункт.',ui.muted) end
 imgui.EndChild()
end
function suite.journalUi()
 local active=suite.data.journal.active
 if active then
  ui.heading('Смена идёт · '..ui.duration(os.time()-active.started))
  if ui.primary('Завершить смену',0,32) then suite.endShift() end
 else if ui.primary(fa.ICON_FA_PLAY..'  Начать смену',0,32) then suite.startShift() end end
 ui.small('Журнал различает отправку команд и сообщения сервера. Он не доказывает успешность действия.')
 suite.startPane('journal');if imgui.Selectable('Текущая смена',suite.journalSelected==0) then suite.journalSelected=0 end
 for i,shift in ipairs(suite.data.journal.history or {}) do if imgui.Selectable(os.date('%d.%m %H:%M',shift.started)..' · '..ui.duration((shift.finished or os.time())-shift.started)..'##shift'..i,suite.journalSelected==i) then suite.journalSelected=i end end
 suite.nextPane('journal');local shift=suite.journalSelected==0 and active or (suite.data.journal.history or {})[suite.journalSelected or 0]
 if shift then
  ui.heading(shift.organization or 'Смена');ui.small(os.date('%d.%m.%Y %H:%M',shift.started)..' · '..ui.duration((shift.finished or os.time())-shift.started))
  local counts={sent=0,server=0};for _,event in ipairs(shift.events or {}) do if counts[event.kind] then counts[event.kind]=counts[event.kind]+1 end end
  ui.wrapped('Команд отправлено: '..counts.sent..'   ·   Сообщений сервера: '..counts.server,ui.muted)
  if ui.m3.button('Сохранить отчёт .txt') then suite.report(shift) end
  if shift==active then
   local note=suite.buffer('shift_note','',512);imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##shift_note','Заметка для журнала',note,512)
   if ui.m3.smallButton('Добавить заметку') and str(note):find('%S') then suite.log('note',str(note));ffi.fill(note,512) end
  end
  imgui.Separator()
  local names={sent='Отправлено',server='Сервер',note='Заметка',scenario='Сценарий',system='Система'}
  for _,event in ipairs(shift.events or {}) do ui.small(os.date('%H:%M:%S',event.at)..' · '..(names[event.kind] or event.kind));ui.wrapped(event.text,ui.text);imgui.Spacing() end
  if shift.dropped then ui.small('Ранних записей удалено из-за лимита: '..shift.dropped) end
 else ui.wrapped('Начни смену или выбери прошлую слева. Хранятся последние 30 смен.',ui.muted) end
 imgui.EndChild()
end
function ui.workspace()
 workspaceChoice=hubTabs('workspace',{'Правила и FAQ','Закладки','Заметки и задачи','Напоминания','Журнал смены'},workspaceChoice)
 if workspaceChoice==0 then ui.rules() elseif workspaceChoice==1 then suite.bookmarksUi() elseif workspaceChoice==2 then ui.notebook() elseif workspaceChoice==3 then ui.reminders() else suite.journalUi() end
end
function suite.profilesUi()
 suite.toggle('Автоматически выбирать привязанный профиль',suite.data,'autoProfiles')
 ui.small('Привязка: сервер + персонаж + организация. Профиль сохраняет бинды, РП, сектора, сценарии, фразы и тему.')
 suite.startPane('profiles')
 if ui.primary('+ Сохранить текущие',-1,32) then local p={id=suite.id('profile'),title='Профиль '..(#suite.data.profiles+1),settings=suite.snapshot()};suite.data.profiles[#suite.data.profiles+1]=p;suite.profileSelected=p.id;suite.dirty() end
 imgui.Spacing();suite.profileSelected=suite.selectList('profile',suite.data.profiles,suite.profileSelected or (suite.data.profiles[1] or {}).id)
 suite.nextPane('profiles');local p,index=suite.byId(suite.data.profiles,suite.profileSelected)
 if p then
  suite.input(p.id..'_name','Название профиля',p,'title',192)
  ui.wrapped('Активный: '..((suite.profileById(suite.data.activeProfile) or {}).title or 'свои настройки'),ui.muted)
  if ui.primary('Применить профиль',0,32) then suite.applyProfile(p) end
  imgui.SameLine();if ui.m3.button('Обновить снимок',imgui.ImVec2(0,32)) then p.settings=suite.snapshot();suite.dirty();toast('Текущие настройки записаны в профиль') end
  imgui.Spacing();imgui.Separator();ui.heading('Автовыбор')
  ui.wrapped(suite.account()..' · '..(orgNames[org.id] or ''),ui.muted)
  if ui.m3.button('Привязать к этому персонажу и организации') then suite.data.profileLinks[suite.profileKey()]=p.id;suite.appliedKey=nil;suite.dirty() end
  if suite.data.profileLinks[suite.profileKey()]==p.id then ui.wrapped('Привязан к текущей организации.',ui.accent());if ui.m3.smallButton('Убрать привязку') then suite.data.profileLinks[suite.profileKey()]=nil;suite.dirty() end end
  imgui.Spacing();imgui.Separator()
  if ui.m3.smallButton('Удалить профиль') then table.remove(suite.data.profiles,index);for key,id in pairs(suite.data.profileLinks) do if id==p.id then suite.data.profileLinks[key]=nil end end;if suite.data.activeProfile==p.id then suite.data.activeProfile=nil end;suite.profileSelected=nil;suite.dirty() end
 else ui.wrapped('Сохрани текущую настройку как профиль. Пароль автологина, заметки и журнал в снимок не попадают.',ui.muted) end
 imgui.EndChild()
end
function suite.chatUi()
 local c=suite.data.chat;suite.toggle('Выделять важные сообщения',c,'enabled');suite.toggle('Упоминание моего ника',c,'mention');suite.toggle('Сообщения рации',c,'radio');suite.toggle('Короткий звуковой сигнал',c,'sound')
 suite.input('chat_words','Ключевые слова через запятую',c,'keywords',1024,85)
 suite.input('chat_markers','Обозначения рации через запятую',c,'markers',256)
 ui.small('Цвет важных сообщений');local color=new.float[3](c.color[1],c.color[2],c.color[3]);if imgui.ColorEdit3('##chat_color',color) then c.color={color[0],color[1],color[2]};suite.dirty() end
 ui.wrapped('Поиск буквальный, без Lua-шаблонов. Звук срабатывает не чаще одного раза в 3 секунды.',ui.muted)
 local demo=suite.buffer('chat_demo','[R] Нужна помощь',256);imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##chat_demo','Проверить выделение на примере',demo,256)
 ui.wrapped(suite.chatMatches(str(demo)) and 'Это сообщение будет выделено' or 'Совпадений нет',suite.chatMatches(str(demo)) and imgui.ImVec4(c.color[1],c.color[2],c.color[3],1) or ui.muted)
end
function suite.hudUi()
 local h=suite.data.hud;suite.toggle('Показывать компактную панель поверх игры',h,'enabled')
 imgui.Separator();suite.toggle('Организация и форма',h,'organization');suite.toggle('Текущий РП-сценарий',h,'scenario');suite.toggle('Время смены',h,'shift');suite.toggle('Активные напоминания',h,'timers')
 local alpha=new.float(h.alpha);imgui.SetNextItemWidth(-1);ui.small('Непрозрачность');imgui.SetNextItemWidth(-1);if imgui.SliderFloat('##mini_hud',alpha,.25,1,'%.2f') then h.alpha=alpha[0];suite.dirty() end
 imgui.Spacing()
 if ui.primary(fa.ICON_FA_ARROWS_ALT..'  Переместить HUD',0,34) then h.enabled=true;suite.hudOrigin={x=h.x,y=h.y};suite.hudMoving=true;open[0]=false end
 imgui.SameLine();if ui.m3.button('Сбросить положение',imgui.ImVec2(0,34)) then h.x=nil;h.y=nil;suite.dirty() end
 ui.wrapped('Потяни панель за заголовок и нажми «Готово». Esc возвращает прежнее положение.',ui.muted)
end
function suite.settingsUi()
 suite.settingsChoice=hubTabs('suite_settings',{'Профили','Важное в чате','Компактный HUD'},suite.settingsChoice or 0)
 if suite.settingsChoice==0 then suite.profilesUi() elseif suite.settingsChoice==1 then suite.chatUi() else suite.hudUi() end
end
suite.oldWheelSettings=ui.wheelSettings
function ui.wheelSettings()
 suite.wheelChoice=hubTabs('wheel_settings',{'Открытие и форма','Редактор секторов'},suite.wheelChoice or 0)
 if suite.wheelChoice==0 then suite.oldWheelSettings();return end
 if org.id~=0 then suite.wheelPage=hubTabs('wheel_page',{'Гражданские','Моя организация'},suite.wheelPage or 0) else suite.wheelPage=0 end
 local page=suite.wheelPage==1 and 'org' or 'civil';local layout=suite.layout(page);local limit=page=='org' and 7 or 8
 ui.small(page=='org' and ((orgNames[org.id] or '')..' · до 7 секторов + гражданские действия') or 'Общий гражданский набор · до 8 секторов')
 for i,a in ipairs(layout) do
  imgui.PushIDStr(a.id);ui.heading('Сектор '..i)
  suite.toggle('Показывать',a,'enabled');suite.input(a.id..'_title','Название (коротко)',a,'title',192)
  suite.input(a.id..'_template','Команда · {id} — цель, {value} — ввод параметров',a,'template',512)
  local options={none='Без дополнительного ввода',money='Ввод суммы',price='Ввод стоимости',params='Ввод параметров',order={'none','money','price','params'}}
  local input=suite.choose('##sector_input',a.input or 'none',options);if input~=a.input then a.input=input;suite.dirty() end
  if page=='org' then local rank=new.int(tonumber(a.rank) or 0);imgui.SetNextItemWidth(-1);ui.small('Минимальный ранг');imgui.SetNextItemWidth(-1);if imgui.SliderInt('##sector_rank',rank,0,10) then a.rank=rank[0];suite.dirty() end end
  if ui.m3.smallButton(fa.ICON_FA_ARROW_UP..'##sector_up') and i>1 then layout[i],layout[i-1]=layout[i-1],layout[i];suite.dirty() end
  imgui.SameLine();if ui.m3.smallButton(fa.ICON_FA_ARROW_DOWN..'##sector_down') and i<#layout then layout[i],layout[i+1]=layout[i+1],layout[i];suite.dirty() end
  imgui.SameLine();if ui.m3.smallButton('Удалить сектор') then table.remove(layout,i);suite.dirty();imgui.PopID();break end
  imgui.Separator();imgui.PopID()
 end
 if #layout<limit and ui.m3.button('+ Свой сектор',imgui.ImVec2(0,32)) then layout[#layout+1]={id=suite.id('sector'),title='Новое действие',template='/pass {id}',enabled=true,input='none',rank=0};suite.dirty() end
 imgui.SameLine();if ui.m3.button('Вернуть стандартный набор',imgui.ImVec2(0,32)) then suite.data.layouts[suite.layoutKey(page)]=suite.defaultLayout(page);suite.dirty() end
 ui.wrapped('Сектора организации доступны только на службе. Для команд 9–10 рангов сохраняется проверка ранга. Доступ на сервере определяет сам сервер.',ui.muted)
end
suite.searchBuf=new.char[256]()
suite.searchFrame=imgui.OnFrame(function() return suite.searchOpen end,function()
 local size=imgui.GetIO().DisplaySize;imgui.SetNextWindowPos(imgui.ImVec2(size.x/2,math.max(20,size.y*.13)),imgui.Cond.Always,imgui.ImVec2(.5,0));imgui.SetNextWindowSize(imgui.ImVec2(math.min(780,size.x-40),math.min(620,size.y-70)),imgui.Cond.Always)
 imgui.Begin('Поиск по NOVA##universal_search',nil,imgui.WindowFlags.NoResize+imgui.WindowFlags.NoCollapse)
 if suite.searchFocus then imgui.SetKeyboardFocusHere();suite.searchFocus=false end
 imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##global_search','Команда, правило, сценарий, настройка…',suite.searchBuf,256)
 local query=str(suite.searchBuf)
 if suite.searchQuery~=query or suite.indexDirty then suite.searchQuery=query;suite.searchResults=suite.find(query);suite.indexDirty=false end
 ui.small('Ctrl+K — открыть · Esc — закрыть. Выбор результата открывает нужный раздел.')
 imgui.Separator();imgui.BeginChild('search_results',imgui.ImVec2(0,0),false)
 for i,result in ipairs(suite.searchResults or {}) do
  imgui.PushIDStr('search_'..i)
  if imgui.Selectable(suite.short(result.title,70),false) then suite.route(result) end
  ui.wrapped(suite.short(result.subtitle or '',150),ui.muted);imgui.Separator();imgui.PopID()
 end
 if query=='' then ui.wrapped('Начни вводить название или нужные слова.',ui.muted) elseif #(suite.searchResults or {})==0 then ui.wrapped('Ничего не найдено.',ui.muted) end
 imgui.EndChild();imgui.End()
end)
suite.searchFrame.HideCursor=false;suite.searchFrame.LockPlayer=true
suite.hudFrame=imgui.OnFrame(function()return suite.stats and suite.stats.visible()end,function()suite.stats.draw()end)

suite.hudFrame.HideCursor=true;suite.hudFrame.LockPlayer=false
suite.dirty()

end
do
ui.m3={surface=imgui.ImVec4(.078,.071,.094,1),low=imgui.ImVec4(.114,.106,.137,1),container=imgui.ImVec4(.145,.133,.173,1),high=imgui.ImVec4(.19,.173,.22,1),outline=imgui.ImVec4(.32,.29,.36,1)}
ui.text=imgui.ImVec4(.91,.89,.93,1);ui.muted=imgui.ImVec4(.77,.74,.81,1)
ui.m3.nativeButton=imgui.Button
function ui.m3.tooltip(text)
 imgui.BeginTooltip();imgui.TextUnformatted(tostring(text or ''));imgui.EndTooltip()
end
function ui.m3.capsule(draw,pos,width,height,color)
 local radius=math.min(width,height)/2;local packed=ui.m3.color(color)
 -- Единый контур: полупрозрачные края не накладываются на середину кнопки.
 draw:PathClear()
 draw:PathArcTo(imgui.ImVec2(pos.x+width-radius,pos.y+height/2),radius,-math.pi/2,math.pi/2,32)
 draw:PathArcTo(imgui.ImVec2(pos.x+radius,pos.y+height/2),radius,math.pi/2,math.pi*1.5,32)
 draw:PathFillConvex(packed)
end
ui.m3.buttonFade={}
function ui.m3.blend(a,b,t)return imgui.ImVec4(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z+(b.z-a.z)*t,a.w+(b.w-a.w)*t)end
function ui.m3.paintButton(label,width,height)
 local pos=imgui.GetCursorScreenPos();local key=tonumber(imgui.GetIDStr('##nova_pill_'..label));local clicked=imgui.InvisibleButton('##nova_pill_'..label,imgui.ImVec2(width,height))
 local hovered=imgui.IsItemHovered();local active=imgui.IsItemActive();local colors=imgui.GetStyle().Colors
 local color=colors[active and imgui.Col.ButtonActive or hovered and imgui.Col.ButtonHovered or imgui.Col.Button]
 if cfg.main.animations~=false then
  local prior=ui.m3.buttonFade[key] or color;local dt=math.min(1,(imgui.GetIO().DeltaTime or .016)*18);color=ui.m3.blend(prior,color,dt)
  ui.m3.buttonFade[key]=imgui.ImVec4(color.x,color.y,color.z,color.w)
 end
 local draw=imgui.GetWindowDrawList();ui.m3.capsule(draw,pos,width,height,color)
 local visible=label:gsub('##.*$','');local textSize=imgui.CalcTextSize(visible)
 local inset=width<=height and 2 or 8
 draw:PushClipRect(imgui.ImVec2(pos.x+inset,pos.y),imgui.ImVec2(pos.x+width-inset,pos.y+height),true)
 if #visible==3 and (visible:byte(1) or 0)>=224 and ui.m3.centerGlyph then ui.m3.centerGlyph(draw,pos.x+width/2,pos.y+height/2,visible,imgui.GetFont(),imgui.GetFontSize(),colors[imgui.Col.Text])
 else ui.m3.textAt(draw,pos.x+math.max(inset,(width-textSize.x)/2),pos.y+(height-imgui.GetFontSize())/2,visible,colors[imgui.Col.Text],imgui.GetFont(),imgui.GetFontSize())end
 draw:PopClipRect()
 if hovered and textSize.x>width-16 then ui.m3.tooltip(visible) end
 return clicked
end
function ui.m3.button(label,size)
 label=tostring(label or '')
 -- gsub возвращает ещё и число замен. В FFI передаётся только строка.
 local visible=label:gsub('##.*$','')
 local available=math.max(1,imgui.GetContentRegionAvail().x);size=size or imgui.ImVec2(0,0)
 local width=size.x
 if width>0 then width=math.min(width,available) elseif width==0 then width=math.min(available,imgui.CalcTextSize(visible).x+24) end
 local fontHeight=imgui.GetFontSize();local normal=math.max(30,fontHeight+10)
 local height=size.y>0 and math.max(fontHeight+8,math.min(size.y,normal)) or normal
 if width<0 then width=math.max(1,available+width) else width=math.min(available,math.max(height,width)) end
 return ui.m3.paintButton(label,width,height)
end
function ui.m3.iconButton(label,diameter)
 return ui.m3.paintButton(tostring(label or ''),diameter,diameter)
end
function ui.m3.smallButton(label)
 imgui.PushStyleVarVec2(imgui.StyleVar.FramePadding,imgui.ImVec2(10,5))
 local clicked=ui.m3.button(label,imgui.ImVec2(0,28));imgui.PopStyleVar();return clicked
end
function ui.small(text)
 if uiFonts.small then imgui.PushFont(uiFonts.small) end
 ui.wrapped(tostring(text or ''),ui.muted)
 if uiFonts.small then imgui.PopFont() end
end
function ui.m3.color(color)
 return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(color.x,color.y,color.z,color.w*(imgui.GetStyle().Alpha or 1)))
end
function ui.m3.tonal(hover)
 local mix=hover and .25 or .14
 return imgui.ImVec4(.07+accent[0]*mix,.07+accent[1]*mix,.07+accent[2]*mix,1)
end
function ui.m3.textAt(draw,x,y,text,color,font,size,width)
 font=font or imgui.GetFont();size=size or font.FontSize or 13
 draw:AddTextFontPtr(font,size,imgui.ImVec2(x,y),ui.m3.color(color or ui.text),tostring(text or ''),nil,width or 0)
end
function ui.m3.fit(text,width,font)
 text=tostring(text or '')
 if font then imgui.PushFont(font) end
 if imgui.CalcTextSize(text).x<=width then if font then imgui.PopFont() end;return text end
 local out='';for char in text:gmatch('[%z\1-\127\194-\244][\128-\191]*') do if imgui.CalcTextSize(out..char..'…').x>width then break end;out=out..char end
 if font then imgui.PopFont() end;return out..'…'
end
function ui.primary(label,width,height)
 local light=accent[0]*.2126+accent[1]*.7152+accent[2]*.0722
 imgui.PushStyleVarFloat(imgui.StyleVar.FrameRounding,22)
 imgui.PushStyleColor(imgui.Col.Button,ui.accent());imgui.PushStyleColor(imgui.Col.ButtonHovered,imgui.ImVec4(math.min(1,accent[0]+.09),math.min(1,accent[1]+.09),math.min(1,accent[2]+.05),1));imgui.PushStyleColor(imgui.Col.ButtonActive,imgui.ImVec4(accent[0]*.86,accent[1]*.86,accent[2]*.86,1))
 imgui.PushStyleColor(imgui.Col.Text,light>.52 and imgui.ImVec4(.11,.065,.18,1) or ui.text)
 local clicked=ui.m3.button(label,imgui.ImVec2(width or -1,height or 40))
 imgui.PopStyleColor(4);imgui.PopStyleVar();return clicked
end
function ui.card(id,width,height,title,description)
 imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.container);imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(18,18))
 imgui.BeginChild(id,imgui.ImVec2(width or 0,height or 0),false,imgui.WindowFlags.AlwaysUseWindowPadding)
 if title then ui.heading(title) end;if description then ui.small(description) end
end
function ui.endcard()imgui.EndChild();imgui.PopStyleVar();imgui.PopStyleColor()end
function ui.m3.section(title,description)
 imgui.Spacing();ui.heading(title);if description then ui.small(description) end;imgui.Spacing()
end
function ui.m3.navIconX(width)return width<120 and width/2 or 18 end
function ui.navigation(id,title,icon)
 local pos=imgui.GetCursorScreenPos();local width=imgui.GetContentRegionAvail().x;local compact=width<120
 local height=34;local clicked=imgui.InvisibleButton('##m3_nav_'..id,imgui.ImVec2(width,height));local hovered=imgui.IsItemHovered();local chosen=activeTab[0]==id
 local goal=chosen and 1 or hovered and .45 or 0;local previous=ui.navFade[id] or goal;local fade=cfg.main.animations==false and goal or previous+(goal-previous)*math.min(1,(imgui.GetIO().DeltaTime or .016)*15);ui.navFade[id]=fade
 local draw=imgui.GetWindowDrawList()
 if fade>.01 then ui.m3.capsule(draw,pos,width,height,imgui.ImVec4(.07+accent[0]*.25,.07+accent[1]*.25,.07+accent[2]*.25,fade)) end
 local color=chosen and ui.accent() or hovered and ui.text or ui.muted
 local fontSize=uiFonts.body and uiFonts.body.FontSize or 13;local y=pos.y+(height-fontSize)/2
 local iconWidth=imgui.CalcTextSize(icon or '').x
 ui.m3.centerGlyph(draw,pos.x+ui.m3.navIconX(width),pos.y+height/2,icon or '',uiFonts.body,fontSize,color)
 if not compact then ui.m3.textAt(draw,pos.x+36,y,ui.m3.fit(title,width-44),color,uiFonts.body,fontSize) end
 if hovered and compact then imgui.SetTooltip(title) end
 if clicked then activeTab[0]=id;if id==11 then workspaceChoice=-1 elseif id==2 then suite.actionChoice=-1 elseif id==9 then suite.organizationChoice=-1 elseif id==13 then suite.settingsChoice=-1 elseif id==8 then suite.wheelChoice=0;ui.m3.iconPicker=nil elseif id==0 then ui.m3.homeChoice=0 end;capture={kind='',index=0} end
end
-- Сегменты переносятся целиком и никогда не выходят за доступную ширину.
hubTabs=function(id,labels,choice)
 local avail=imgui.GetContentRegionAvail().x;local used=0
 for i,label in ipairs(labels) do
  local width=math.min(avail,imgui.CalcTextSize(label).x+24)
  if i>1 and used+10+width<=avail then imgui.SameLine();used=used+10 else used=0 end
  local selected=choice==i-1
  imgui.PushStyleVarFloat(imgui.StyleVar.FrameRounding,20)
  imgui.PushStyleColor(imgui.Col.Button,selected and ui.m3.tonal(true) or ui.m3.high)
  imgui.PushStyleColor(imgui.Col.Text,selected and ui.accent() or ui.muted)
  if ui.m3.button(label..'##'..id..i,imgui.ImVec2(width,32)) then choice=i-1 end
  imgui.PopStyleColor(2);imgui.PopStyleVar();used=used+width
 end
 imgui.Spacing();imgui.Spacing();return choice
end
function ui.m3.tile(id,title,description,icon,width,height,action)
 local pos=imgui.GetCursorScreenPos();height=math.max(height or 88,60+2*(uiFonts.small and uiFonts.small.FontSize or 14))
 local clicked=imgui.InvisibleButton('##m3_tile_'..id,imgui.ImVec2(width,height));local hovered=imgui.IsItemHovered();local draw=imgui.GetWindowDrawList()
 draw:AddRectFilled(pos,imgui.ImVec2(pos.x+width,pos.y+height),ui.m3.color(hovered and ui.m3.tonal(true) or ui.m3.container),16)
 draw:AddCircleFilled(imgui.ImVec2(pos.x+28,pos.y+26),14,ui.m3.color(ui.m3.tonal(true)),32)
 ui.m3.centerGlyph(draw,pos.x+28,pos.y+26,icon or fa.ICON_FA_BOLT,uiFonts.body,13,ui.accent())
 ui.m3.textAt(draw,pos.x+52,pos.y+26-(uiFonts.heading and uiFonts.heading.FontSize or 15)/2,ui.m3.fit(title,width-68,uiFonts.heading),ui.text,uiFonts.heading,15)
 ui.m3.textAt(draw,pos.x+16,pos.y+48,description,ui.muted,uiFonts.small,11,width-32)
 if clicked then action() end
end
function ui.m3.go(tab,sub)
 if tab==14 and org.id~=0 then tab=9;sub=2 end
 activeTab[0]=tab
 if tab==11 then workspaceChoice=sub==nil and -1 or sub elseif tab==2 then suite.actionChoice=sub==nil and -1 or sub elseif tab==9 then suite.organizationChoice=sub==nil and -1 or sub elseif tab==8 then suite.wheelChoice=sub or 0;ui.m3.iconPicker=nil elseif tab==13 then suite.settingsChoice=sub==nil and -1 or sub end
end
function ui.home()
 local width=imgui.GetContentRegionAvail().x
 local heroHeight=width<460 and 108 or 96
 ui.card('m3_welcome',0,heroHeight)
 if novaLogo and width>470 then imgui.Image(novaLogo,imgui.ImVec2(48,48));imgui.SameLine(0,14) end
 imgui.BeginGroup();ui.small('FLIN NOVA');if width>460 then ui.title('Твой игровой центр') else ui.heading('Твой игровой центр') end;ui.small('Самое нужное — в одном касании.');imgui.EndGroup();ui.endcard()
 local cols,cell=ui.columns(195,3)
 local shift=suite.data.journal.active
 local stats={{'Сессия',ui.duration(os.time()-sessionStarted)},{'Задачи на сегодня',ui.doneCount()..' / 6'},{'Смена',shift and ui.duration(os.time()-shift.started) or 'Не начата'}}
 for i,item in ipairs(stats) do
  if (i-1)%cols~=0 then imgui.SameLine() end
  ui.card('m3_stat_'..i,cell,72);ui.small(item[1]);ui.heading(item[2]);ui.endcard()
 end
 ui.m3.section('Быстрый доступ')
 local tiles={
  {'organization',org.id~=0 and 'Моя организация' or 'Организация',org.id~=0 and 'Команды и РП твоей фракции' or 'Выбрать организацию и ранг',fa.ICON_FA_BUILDING,function()ui.m3.go(org.id~=0 and 9 or 10)end},
  {'rules','Правила и FAQ','Нужные документы и законодательство',fa.ICON_FA_BOOK_OPEN,function()ui.m3.go(14)end},
  {'wheel','Круговое меню','Действия по игроку и свои сектора',fa.ICON_FA_CROSSHAIRS,function()ui.m3.go(8,1)end},
  {'scenarios','РП-сценарии','Редактор процедур и быстрых фраз',fa.ICON_FA_LIST_OL,function()ui.m3.go(2,2)end},
  {'shift','Журнал смены','Учёт работы, заметки и отчёты',fa.ICON_FA_CLIPBOARD_LIST,function()ui.m3.go(11,4)end},
  {'reminders','Напоминания','Таймеры задач и калькулятор чата',fa.ICON_FA_BELL,function()ui.m3.go(11,3)end}
 }
 cols,cell=ui.columns(215,3)
 for i,tile in ipairs(tiles) do if (i-1)%cols~=0 then imgui.SameLine() end;ui.m3.tile(tile[1],tile[2],tile[3],tile[4],cell,88,tile[5]) end
 imgui.Spacing()
 if ui.m3.button(fa.ICON_FA_COMMENT..'  Быстрые фразы##home',imgui.ImVec2(0,38)) then ui.m3.go(2,1) end
 if imgui.GetContentRegionAvail().x>590 then imgui.SameLine() end
 if ui.m3.button(fa.ICON_FA_CLOCK..'  Часы и HUD##home',imgui.ImVec2(0,38)) then ui.m3.go(13,2) end
end
function ui.orgSettings()
 ui.card('m3_org_current',0,100)
 ui.small('ТЕКУЩАЯ ОРГАНИЗАЦИЯ');ui.heading(orgNames[org.id] or 'Гражданский')
 ui.small('Ранг: '..(org.rank==0 and 'не выбран' or tostring(org.rank))..' · ручной выбор');ui.endcard()
 ui.m3.section('Организация','Служебная статистика считывается из пакета CEF без показа окна и захвата ввода. Ранг остаётся ручным.')
 if imgui.Checkbox('Определять организацию автоматически',orgAuto) then cfg.organization.automatic=orgAuto[0];saveConfig() end
 if org.pending>0 then ui.small('Скрытый сбор статистики из CEF…') elseif ui.m3.button('Обновить организацию',imgui.ImVec2(0,40)) then orgRefresh() end
 if org.lastStatus then ui.small(org.lastStatus)end
 ui.small('Перехват работает только во время запроса NOVA и только для проверенной сборки FlinUI. Ручные /mm и /stats открываются как обычно.')
 ui.field('Организация вручную',function()
  if imgui.BeginCombo('##m3_org_manual',orgNames[org.id]) then
   for id=0,25 do if orgNames[id] and imgui.Selectable(orgNames[id],org.id==id) then setOrg(id,cfg.organization['manual_rank_'..id] or 0,'ручной выбор') end end
   imgui.EndCombo()
  end
 end)
 ui.small('Чтобы закрепить ручной выбор организации, выключи её автоматическое определение.')
 ui.field('Мой ранг · только вручную',function()
  if imgui.BeginCombo('##m3_rank_manual',org.rank==0 and 'Не выбран' or ('Ранг '..org.rank)) then
   for rank=0,10 do if imgui.Selectable(rank==0 and 'Не выбран' or ('Ранг '..rank),org.rank==rank) then setOrg(org.id,rank,'ручной выбор') end end
   imgui.EndCombo()
  end
 end)
 ui.m3.section('РП и взаимодействие')
 if imgui.Checkbox('Авто-РП при вводе команд',rpEnabled) then cfg.roleplay.enabled=rpEnabled[0];saveConfig() end
 ui.field('Пауза между строками РП, мс',function()if imgui.SliderInt('##m3_rp_delay',rpDelay,1000,4000) then cfg.roleplay.delay=rpDelay[0];saveConfig() end end)
 ui.small('Команды руководства видны при выбранном ранге 9–10. Доступ к командам проверяет сервер.')
 if ui.primary(fa.ICON_FA_CROSSHAIRS..'  Настроить круговое меню',0,40) then ui.openWheelSettings() end
end
function ui.roleplayEditor(cmd)
 if not rpBuffers[cmd] then rpBuffers[cmd]=new.char[2048](rpText(cmd)) end
 ui.small('РП-отыгровка');imgui.InputTextMultiline('##m3_rp_'..cmd,rpBuffers[cmd],2048,imgui.ImVec2(-1,150))
 ui.small('Каждая строка начинается с /me, /do или /todo. Пауза задаётся в настройках организации.')
 local half=(imgui.GetContentRegionAvail().x-12)/2
 if ui.primary('Сохранить##m3_rp',half,40) then cfg.roleplay['text_'..cmd]=str(rpBuffers[cmd]):gsub('\r',''):gsub('\n','\\n');saveConfig();toast('Отыгровка сохранена') end
 imgui.SameLine();if ui.m3.button('Сбросить##m3_rp',imgui.ImVec2(half,40)) then cfg.roleplay['text_'..cmd]=nil;rpBuffers[cmd]=new.char[2048](rpText(cmd));saveConfig();toast('Восстановлен стандартный текст') end
end
function ui.faction()
 if org.id==0 then ui.m3.go(10);return end
 ui.small((orgNames[org.id] or '')..' · ранг '..org.rank..' выбран вручную')
 if org.busy and ui.m3.button('Остановить отыгровку',imgui.ImVec2(0,40)) then org.epoch=org.epoch+1;org.busy=false;suite.cancelTask() end
 if org.rank<9 then ui.factionSection=0 end
 -- Группа выбрана карточкой «Действия организации» либо «Руководство».
 imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##m3_faction_search','Найти команду или действие',orgSearch,128)
 local list=ui.factionSection==1 and leadership.commands or factionSets[orgTypes[org.id]]
 if not list then ui.small('Для этой организации команды ещё не добавлены.');return end
 for cmd in list:gmatch('%S+') do
  local title=desc[cmd] or ('Команда /'..cmd)
  if lowerUtf8(cmd..' '..title):find(lowerUtf8(str(orgSearch)),1,true) then
   imgui.PushIDStr('m3_faction_'..cmd)
   if imgui.CollapsingHeader('/'..cmd..' — '..title) then
    ui.small('/'..cmd..(syntax[cmd] or ' · параметры уточняются в подсказке сервера'))
    if cmd~='fstats' or org.rank>=9 then if ui.m3.button('Ввести команду',imgui.ImVec2(0,38)) then prepareChat('/'..cmd..' ') end else ui.small('Требуется ранг 9') end
    ui.roleplayEditor(cmd);imgui.Spacing()
   end
   imgui.PopID()
  end
 end
end
function ui.m3.documentTitle(item)
 local prefix=ui.ruleScope();return prefix and ('Документы · '..prefix) or 'Общие документы'
end
function ui.rules()
 local query=lowerUtf8(str(rulesSearch));local width=imgui.GetContentRegionAvail().x
 imgui.SetNextItemWidth(math.max(100,width-162));imgui.InputTextWithHint('##m3_rules_search','Поиск по документам и пунктам',rulesSearch,128)
 imgui.SameLine();if ui.m3.button(rules.busy and 'Остановить##m3_rules' or (fa.ICON_FA_SYNC_ALT..'  Обновить'),imgui.ImVec2(150,40)) then updateRules() end
 ui.small((ui.ruleScope() or 'Гражданский')..' · общие правила и законодательство')
 if rules.status~='' then ui.small(rules.status) end
 imgui.SetNextItemWidth(math.max(150,width-178))
 if imgui.BeginCombo('##m3_rule_type',documentTypes[documentTypeFilter+1]) then
  for i,title in ipairs(documentTypes) do if imgui.Selectable(title,documentTypeFilter==i-1) then documentTypeFilter=i-1;ruleQueryPrevious='\0' end end;imgui.EndCombo()
 end
 imgui.SameLine();if ui.m3.button(ruleExpanded and 'Список тем##m3_rules' or 'На всю ширину##m3_rules',imgui.ImVec2(166,40)) then ruleExpanded=not ruleExpanded end
 query=lowerUtf8(str(rulesSearch));local results={};local visible=false
 for i,item in ipairs(rules.items) do if ruleMatches(item,query) then results[#results+1]=i;if rules.selected==i then visible=true end end end
 if not visible then rules.selected=results[1] or 0 end
 if query~=ruleQueryPrevious then ruleQueryPrevious=query;ruleReaderKey='' end
 if width<620 then
  imgui.SetNextItemWidth(-1)
  if imgui.BeginCombo('##m3_compact_document',(rules.items[rules.selected] or {}).title or 'Выбери документ') then
   for _,i in ipairs(results) do if imgui.Selectable(ui.m3.fit(rules.items[i].title,width-40),rules.selected==i) then rules.selected=i;ruleReaderKey='' end end;imgui.EndCombo()
  end
 elseif not ruleExpanded then
  local listWidth=math.min(270,math.max(180,width*.27))
  imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.container);imgui.BeginChild('m3_rule_topics',imgui.ImVec2(listWidth,0),false,imgui.WindowFlags.AlwaysUseWindowPadding)
  ui.small('ДОКУМЕНТЫ · '..#results)
  for _,i in ipairs(results) do
   local item=rules.items[i];local pos=imgui.GetCursorScreenPos();local w=imgui.GetContentRegionAvail().x
   local h=math.max(64,imgui.CalcTextSize(item.title or '',nil,false,math.max(80,w-28)).y+30)
   local clicked=imgui.InvisibleButton('##m3_rule_'..i,imgui.ImVec2(w,h));local hovered=imgui.IsItemHovered();local draw=imgui.GetWindowDrawList()
   draw:AddRectFilled(pos,imgui.ImVec2(pos.x+w,pos.y+h),ui.m3.color(rules.selected==i and ui.m3.tonal(true) or hovered and ui.m3.high or ui.m3.container),14)
   ui.m3.textAt(draw,pos.x+14,pos.y+14,item.title or 'Документ',rules.selected==i and ui.accent() or ui.text,uiFonts.body,13,w-28)
   if clicked then rules.selected=i;ruleReaderKey='' end
  end
  if #results==0 then ui.small('Здесь пока нет подходящих документов. Обнови библиотеку.') end
  imgui.EndChild();imgui.PopStyleColor();imgui.SameLine()
 end
 imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.container);imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(22,20))
 imgui.BeginChild('m3_rule_reader',imgui.ImVec2(0,0),false,imgui.WindowFlags.AlwaysUseWindowPadding)
 local item=rules.items[rules.selected]
 if item and ui.documentVisible(item) then
  local key=tostring(rules.selected)..':'..tostring(item.updated)..':'..tostring(#(item.text or ''))..':'..query..':'..tostring(ruleOnlyMatches[0]);local changed=key~=ruleReaderKey
  if changed then ruleReaderKey=key;ruleRendered=ruleBlocks(item.text or '') end
 if uiFonts.heading then imgui.PushFont(uiFonts.heading) end;ui.wrapped(item.title or 'Документ',ui.accent());if uiFonts.heading then imgui.PopFont() end;ui.small((item.section or '')..' · '..(item.updated or 'Не обновлён'))
 local documentSaved=suite.bookmarkFor(item.url,item.text)~=nil
 if ui.m3.starButton('document',documentSaved,documentSaved and 'Документ в избранном' or 'Сохранить документ') then ui.m3.toggleBookmark(item) end
  if ui.m3.smallButton(fa.ICON_FA_EXTERNAL_LINK_ALT..'  На форуме##m3_rule') then ui.openUrl(item.url) end
  imgui.SameLine();if ui.m3.smallButton(fa.ICON_FA_SYNC_ALT..'  Обновить тему##m3_rule') and not rules.busy then updateRules(item) end
  if query~='' then imgui.Checkbox('Показывать только найденные пункты',ruleOnlyMatches) end
  imgui.Spacing();imgui.Separator();imgui.Spacing();suite.ruleNumber=0;suite.didRuleJump=false;suite.rememberRule(item)
  local matches=0
 for _,block in ipairs(ruleRendered) do local match=query~='' and lowerUtf8(block.scopeText or block.text):find(query,1,true)~=nil;if match then matches=matches+1 end;if query=='' or not ruleOnlyMatches[0] or match then suite.ruleParagraph(item,block) end end
  if query~='' and ruleOnlyMatches[0] and matches==0 then ui.small('Совпадение найдено в названии. Выключи фильтр пунктов, чтобы прочитать документ.') end
  if changed and not suite.didRuleJump then imgui.SetScrollY(0) end
 else ui.small('Выбери документ. Здесь доступны материалы твоей организации и общие документы.') end
 imgui.EndChild();imgui.PopStyleVar();imgui.PopStyleColor()
end
function suite.bookmarksUi()
 local visible={};for _,b in ipairs(suite.data.bookmarks) do if ui.documentVisible({title=b.title,url=b.url}) then visible[#visible+1]=b end end
 if suite.data.lastRule then
  local last;for _,r in ipairs(rules.items) do if r.url==suite.data.lastRule.url and ui.documentVisible(r) then last=r;break end end
  if last and ui.m3.button('Продолжить чтение',imgui.ImVec2(0,38)) then suite.openRule(last.url,suite.data.lastRule.paragraph) end
 end
 suite.startPane('bookmarks')
 if not suite.byId(visible,suite.selectedBookmark) then suite.selectedBookmark=(visible[1] or {}).id end
 suite.selectedBookmark=suite.selectList('bookmark',visible,suite.selectedBookmark)
 if #visible==0 then ui.small('Сохрани нужный пункт звёздочкой рядом с текстом правил.') end
 suite.nextPane('bookmarks');local b,index=suite.byId(suite.data.bookmarks,suite.selectedBookmark)
 if b and ui.documentVisible({title=b.title,url=b.url}) then
  ui.heading(b.title);ui.wrapped(b.text,ui.text);imgui.Spacing();suite.input(b.id..'_note','Личная заметка',b,'note',2048,110)
  if ui.primary('Открыть в документе',-1,40) then suite.openRule(b.url,b.text) end
  if ui.m3.smallButton('Удалить закладку') then table.remove(suite.data.bookmarks,index);suite.selectedBookmark=nil;suite.dirty() end
 end
 imgui.EndChild()
end
suite.m3Clock=ui.clock
function suite.settingsUi()
 suite.settingsChoice=hubTabs('m3_personal',{'Профили','Чат','HUD','Часы CTime'},suite.settingsChoice or 0)
 if suite.settingsChoice==0 then suite.profilesUi() elseif suite.settingsChoice==1 then suite.chatUi() elseif suite.settingsChoice==2 then suite.hudUi() else suite.m3Clock() end
end
function ui.m3.normalizePage()
 if activeTab[0]==11 and workspaceChoice==0 then ui.m3.go(14)end
 if activeTab[0]==1 then activeTab[0]=0;ui.m3.homeChoice=1 end
 if activeTab[0]==12 then activeTab[0]=0;ui.m3.homeChoice=informationChoice==1 and 1 or 2 end
 if activeTab[0]==4 then activeTab[0]=13;suite.settingsChoice=4 end
 if activeTab[0]==3 then activeTab[0]=11;workspaceChoice=3 end
 if activeTab[0]==7 then activeTab[0]=11;workspaceChoice=2 end
 if activeTab[0]==6 then activeTab[0]=13;suite.settingsChoice=3 end
 if activeTab[0]==9 and org.id==0 then activeTab[0]=10 end
end
function ui.m3.footer()
 if uiFonts.footer then imgui.PushFont(uiFonts.footer) end
 imgui.PushStyleColor(imgui.Col.Text,imgui.ImVec4(.55,.52,.60,1));imgui.TextUnformatted('FLIN NOVA '..APP_VERSION..'  ·  ');imgui.SameLine(0,0);imgui.TextUnformatted('t.me/flin_nova')
 if imgui.IsItemClicked(0) then ui.openUrl('https://t.me/flin_nova') end
 imgui.PopStyleColor();if uiFonts.footer then imgui.PopFont() end
end
function ui.m3.layout(screenWidth,screenHeight)
 local width=math.max(400,math.min(1120,screenWidth-32))
 local height=math.max(360,math.min(740,screenHeight-32))
 local rail=cfg.main.sidebar_collapsed==true or width<960
 return {width=width,height=height,rail=rail,nav=rail and 58 or 216,body=height-100}
end
function ui.m3.headerLayout(width,nameWidth,nameHeight,versionHeight,hasLogo)
 local searchWidth=width<620 and 124 or 180
 local nameX=hasLogo and 40 or 0
 local searchX=width-34-10-searchWidth
 local versionX=nameX+nameWidth+12
 return {height=40,logoX=0,logoY=6,logoSize=28,nameX=nameX,nameY=(40-nameHeight)/2,versionX=versionX,versionY=(40-versionHeight)/2,showVersion=versionX+90<searchX-12,searchX=searchX,searchY=3,searchWidth=searchWidth,closeX=width-34,closeY=3,closeSize=34}
end
function ui.m3.header(width)
 imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.surface)
 imgui.BeginChild('m3_topbar',imgui.ImVec2(0,40),false,imgui.WindowFlags.NoScrollbar)
 local pos=imgui.GetCursorScreenPos();local draw=imgui.GetWindowDrawList()
 local nameFont=uiFonts.heading or imgui.GetFont();local versionFont=uiFonts.small or imgui.GetFont()
 imgui.PushFont(nameFont);local nameWidth=imgui.CalcTextSize('FLIN NOVA').x;imgui.PopFont()
 local hasLogo=novaLogo~=nil and width>540
 local h=ui.m3.headerLayout(width,nameWidth,nameFont.FontSize or 18,versionFont.FontSize or 14,hasLogo)

 if hasLogo then imgui.SetCursorPos(imgui.ImVec2(h.logoX,h.logoY));imgui.Image(novaLogo,imgui.ImVec2(h.logoSize,h.logoSize)) end
 ui.m3.textAt(draw,pos.x+h.nameX,pos.y+h.nameY,ui.m3.fit('FLIN NOVA',h.searchX-h.nameX-12,nameFont),ui.text,nameFont,nameFont.FontSize)
 if h.showVersion then ui.m3.textAt(draw,pos.x+h.versionX,pos.y+h.versionY,APP_VERSION,ui.muted,versionFont,versionFont.FontSize) end
 imgui.SetCursorPos(imgui.ImVec2(h.searchX,h.searchY))
 if ui.m3.button((fa.ICON_FA_SEARCH or '')..(width<620 and '  Поиск' or '  Поиск  ·  Ctrl+K')..'##m3_global',imgui.ImVec2(h.searchWidth,34)) then suite.openSearch() end
 imgui.SetCursorPos(imgui.ImVec2(h.closeX,h.closeY))
 if ui.m3.iconButton((fa.ICON_FA_TIMES or 'X')..'##m3_close',h.closeSize) then open[0]=false end
 imgui.EndChild();imgui.PopStyleColor()
end
function ui.m3.draw()
 if suite.pendingTheme then style() end
 suite.inRender=true
 ui.m3.normalizePage()
 ui.m3.pollEscape()
 ui.m3.tokensPopupActive=false
 local io=imgui.GetIO();local layout=ui.m3.layout(io.DisplaySize.x,io.DisplaySize.y)
 local targetNav=layout.nav;ui.m3.navWidth=ui.m3.navWidth or targetNav
 if cfg.main.animations==false then ui.m3.navWidth=targetNav else ui.m3.navWidth=ui.m3.navWidth+(targetNav-ui.m3.navWidth)*math.min(1,(io.DeltaTime or .016)*18)end
 if math.abs(ui.m3.navWidth-targetNav)<.25 then ui.m3.navWidth=targetNav end
 layout.nav=math.floor(ui.m3.navWidth+.5);layout.rail=layout.nav<180
 ui.m3.openFade=cfg.main.animations==false and 1 or math.min(1,(ui.m3.openFade or 0)+(io.DeltaTime or .016)/.16)
 imgui.PushStyleVarFloat(imgui.StyleVar.Alpha,.68+.32*ui.m3.openFade)
 imgui.SetNextWindowSize(imgui.ImVec2(layout.width,layout.height),imgui.Cond.Always)
 imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x/2,io.DisplaySize.y/2),imgui.Cond.FirstUseEver,imgui.ImVec2(.5,.5))
 local flags=imgui.WindowFlags.NoTitleBar+imgui.WindowFlags.NoResize+imgui.WindowFlags.NoCollapse+imgui.WindowFlags.NoScrollbar+imgui.WindowFlags.NoScrollWithMouse
 imgui.Begin('FLIN NOVA##material3',open,flags)
 local rootWidth=imgui.GetContentRegionAvail().x
 ui.m3.header(rootWidth)
 local body=math.max(200,imgui.GetContentRegionAvail().y-28)
 imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.low);imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(8,10))
 imgui.BeginChild('m3_navigation',imgui.ImVec2(layout.nav,body),false,imgui.WindowFlags.AlwaysUseWindowPadding)
 ui.m3.sidebarToggle()
 if not layout.rail then
  local pos=imgui.GetCursorScreenPos();local draw=imgui.GetWindowDrawList();local width=imgui.GetContentRegionAvail().x
  draw:AddCircleFilled(imgui.ImVec2(pos.x+16,pos.y+18),16,ui.m3.color(ui.m3.tonal(true)),40)
  ui.m3.centerGlyph(draw,pos.x+16,pos.y+18,fa.ICON_FA_USER,uiFonts.body,13,ui.accent())
  local name=sampGetGamestate()==3 and suite.selfName() or 'Не подключён'
  ui.m3.textAt(draw,pos.x+40,pos.y+4,ui.m3.fit(name,width-44),ui.text,uiFonts.body,13)
  ui.m3.textAt(draw,pos.x+40,pos.y+23,ui.m3.fit(orgNames[org.id] or 'Гражданский',width-44,uiFonts.small),ui.muted,uiFonts.small,11)
  imgui.Dummy(imgui.ImVec2(0,44));imgui.Separator();imgui.Spacing()
 end
 if not layout.rail then ui.small('ИГРА') end
 ui.navigation(0,'Главная',fa.ICON_FA_HOME);ui.navigation(2,'Действия',fa.ICON_FA_KEYBOARD);ui.navigation(8,'Круговое меню',fa.ICON_FA_CROSSHAIRS)
 if org.id~=0 then ui.navigation(9,'Моя организация',fa.ICON_FA_BUILDING) end
 if not layout.rail then imgui.Spacing();ui.small('ИНСТРУМЕНТЫ') end
 ui.navigation(11,'Органайзер',fa.ICON_FA_BOOK_OPEN)
 if not layout.rail then imgui.Spacing();ui.small('НАСТРОЙКИ') end
 ui.navigation(10,'Организация и РП',fa.ICON_FA_ID_BADGE);ui.navigation(13,'Персонализация',fa.ICON_FA_SLIDERS_H);ui.navigation(5,'Подключение',fa.ICON_FA_USER_LOCK)
 if not layout.rail then imgui.Spacing();imgui.Separator();ui.small('/'..cfg.main.open_cmd..'  ·  '..ui.key(cfg.main.open_key)) end
 imgui.EndChild();imgui.PopStyleVar();imgui.PopStyleColor();imgui.SameLine()
 imgui.PushStyleColor(imgui.Col.ChildBg,ui.m3.low);imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(16,14))
 imgui.BeginChild('m3_workspace',imgui.ImVec2(0,body),false,imgui.WindowFlags.AlwaysUseWindowPadding+imgui.WindowFlags.NoScrollbar+imgui.WindowFlags.NoScrollWithMouse)
 local meta={
  [2]={'Действия','Бинды, фразы и последовательности РП.'},[8]={'Круговое меню','Клавиша открытия, служебная форма, сектора и иконки.'},[9]={'Моя организация','Команды и отыгровки твоей организации.'},
  [11]={'Органайзер','Избранное, заметки, напоминания и журнал смены.'},[14]={'Правила и FAQ','Общие документы и законодательство.'},[10]={'Организация и РП','Организация, ручной ранг и настройки отыгровок.'},[13]={'Персонализация','Выбери нужную группу настроек.'},[4]={'Тема и управление','Внешний вид, команда и клавиша открытия.'},[5]={'Подключение','Автовход и восстановление связи.'},[12]={'Информация','О приложении и справочник команд.'}
 }
 if activeTab[0]==11 and workspaceChoice>=0 then
  local titles={'Правила и FAQ','Избранное','Заметки и задачи','Напоминания','Журнал смены'}
  meta[11]={titles[workspaceChoice+1] or 'Органайзер','Твои документы и инструменты.'}
 end
 if activeTab[0]==2 and (suite.actionChoice or -1)>=0 then
  local titles={'Бинды','Быстрые фразы','РП-сценарии'};meta[2]={titles[suite.actionChoice+1],'Настройка действий и шаблонов.'}
 end
 if activeTab[0]==9 and (suite.organizationChoice or -1)>=0 then
  local titles={'Действия организации','Форма и служебный режим','Правила и FAQ','Организация и РП','Руководство'};meta[9]={titles[suite.organizationChoice+1],'Функции твоей организации.'}
 end
 if activeTab[0]==13 and (suite.settingsChoice or -1)>=0 then
  local titles={'Профили','Настройки чата','Плавающая статистика','Часы CTime','Оформление и управление','Игра','Обновления'}
  meta[13]={titles[suite.settingsChoice+1] or 'Персонализация','Настройки сохраняются автоматически.'}
 end
 if activeTab[0]~=0 then
  local icons={[2]=fa.ICON_FA_KEYBOARD,[8]=fa.ICON_FA_CROSSHAIRS,[9]=fa.ICON_FA_BUILDING,[11]=fa.ICON_FA_BOOK_OPEN,[10]=fa.ICON_FA_ID_BADGE,[13]=fa.ICON_FA_SLIDERS_H,[5]=fa.ICON_FA_USER_LOCK}
  local item=meta[activeTab[0]] or meta[2];ui.title((icons[activeTab[0]] or fa.ICON_FA_COG)..'  '..item[1]);ui.small(item[2]);imgui.Spacing()
 end
 local pageKey=table.concat({activeTab[0],workspaceChoice,suite.settingsChoice or 0,suite.actionChoice or 0,suite.wheelChoice or 0,suite.organizationChoice or -1,ui.m3.homeChoice or 0,ui.factionSection or 0},':')
 if ui.m3.pageKey~=pageKey then ui.m3.pageKey=pageKey;ui.m3.pageProgress=0 end
 ui.m3.pageProgress=cfg.main.animations==false and 1 or math.min(1,(ui.m3.pageProgress or 0)+(io.DeltaTime or .016)/.18)
 local ease=1-(1-ui.m3.pageProgress)^3;local cursor=imgui.GetCursorPos()
 imgui.SetCursorPos(imgui.ImVec2(cursor.x,cursor.y+(1-ease)*7))
 imgui.PushStyleVarFloat(imgui.StyleVar.Alpha,(imgui.GetStyle().Alpha or 1)*(.76+.24*ease))
 imgui.PushStyleColor(imgui.Col.ChildBg,imgui.ImVec4(0,0,0,0))
 imgui.BeginChild('m3_page_'..activeTab[0],imgui.ImVec2(0,0),false)
 local pages={[0]=ui.home,[2]=ui.binds,[8]=ui.players,[9]=ui.faction,[11]=ui.workspace,[10]=ui.orgSettings,[13]=suite.settingsUi,[4]=ui.appearance,[5]=ui.connection,[12]=ui.information,[14]=ui.rulesPage}
 local page=pages[activeTab[0]] or ui.home;page()
 imgui.Dummy(imgui.ImVec2(0,8));imgui.EndChild();imgui.PopStyleColor();imgui.PopStyleVar();imgui.EndChild();imgui.PopStyleVar();imgui.PopStyleColor()
 ui.m3.footer();imgui.End();imgui.PopStyleVar();suite.inRender=false
end
end

do
-- Общие функции новой библиотеки, нативного модуля и визуального редактора.
function ui.m3.syncTheme()
 local function tone(base,mix)return imgui.ImVec4(base+accent[0]*mix,base+accent[1]*mix,base+accent[2]*mix,1)end
 ui.m3.surface=tone(.032,.065);ui.m3.low=tone(.052,.075);ui.m3.container=tone(.075,.105);ui.m3.high=tone(.095,.16);ui.m3.outline=tone(.20,.14)
 ui.muted=tone(.58,.10);ui.text=imgui.ImVec4(.93,.94,.97,1)
end
suite.themeChanged=ui.m3.syncTheme;ui.m3.syncTheme()
function ui.m3.bookmark(item,block)
 local text=block and block.scopeText or item.text
 if not text or text=='' then return end
 local b=suite.bookmarkFor(item.url,text)
 if b then suite.selectedBookmark=b.id;workspaceChoice=1;return end
 suite.data.bookmarks[#suite.data.bookmarks+1]={id=suite.id('bookmark'),url=item.url,title=item.title,scopeTitle=block and block.text or item.title,kind=block and 'section' or 'document',text=text,note='',at=os.time()}
 suite.dirty();toast(block and 'Раздел целиком добавлен в избранное' or 'Документ целиком добавлен в избранное')
end
function ui.m3.toggleBookmark(item,block)
 local text=block and block.scopeText or item.text
 for i,b in ipairs(suite.data.bookmarks) do
  if b.url==item.url and b.text==text then table.remove(suite.data.bookmarks,i);suite.dirty();toast('Удалено из избранного');return end
 end
 ui.m3.bookmark(item,block)
end
function ui.m3.starButton(id,saved,label)
 local height=28;local width=label and math.min(imgui.GetContentRegionAvail().x,imgui.CalcTextSize(label).x+46) or height
 local pos=imgui.GetCursorScreenPos();local clicked=imgui.InvisibleButton('##nova_star_'..id,imgui.ImVec2(width,height));local hovered=imgui.IsItemHovered();local draw=imgui.GetWindowDrawList()
 ui.m3.capsule(draw,pos,width,height,saved and ui.m3.tonal(true) or hovered and ui.m3.high or ui.m3.container)
 local center=imgui.ImVec2(pos.x+14,pos.y+14);local points={}
 for i=0,9 do local angle=-math.pi/2+i*math.pi/5;local radius=i%2==0 and 7 or 3.1;points[#points+1]=imgui.ImVec2(center.x+math.cos(angle)*radius,center.y+math.sin(angle)*radius) end
 local color=ui.m3.color(saved and ui.accent() or ui.muted)
 if saved then for i,p in ipairs(points) do draw:AddTriangleFilled(center,p,points[i%#points+1],color) end
 else draw:PathClear();for _,p in ipairs(points) do draw:PathLineTo(p) end;draw:PathStroke(color,true,1.3) end
 if label then ui.m3.textAt(draw,pos.x+32,pos.y+(height-imgui.GetFontSize())/2,label,saved and ui.accent() or ui.text,imgui.GetFont(),imgui.GetFontSize()) end
 return clicked
end
function suite.ruleParagraph(item,value,noBookmark)
 local block=type(value)=='table' and value or {kind='text',text=tostring(value or '')}
 suite.ruleNumber=(suite.ruleNumber or 0)+1;imgui.PushIDStr('rule_block_'..suite.ruleNumber)
 if block.kind=='heading' then
  imgui.Spacing()
  if not noBookmark then
   local saved=suite.bookmarkFor(item.url,block.scopeText)~=nil
   if ui.m3.starButton('section',saved) then ui.m3.toggleBookmark(item,block) end
   if imgui.IsItemHovered() then ui.m3.tooltip(saved and 'Убрать этот раздел из избранного' or 'Сохранить этот раздел целиком') end
   imgui.SameLine()
  end
  local font=block.level==1 and uiFonts.ruleTitle or uiFonts.ruleHeading
  if font then imgui.PushFont(font) end;ui.wrapped(block.text,ui.accent());if font then imgui.PopFont() end
  imgui.Separator();imgui.Spacing()
 elseif block.kind=='point' then
  local number,body=block.text:match('^(%d+[%d%.]*%.?)%s+(.+)$')
  if number then
   if uiFonts.rulePoint then imgui.PushFont(uiFonts.rulePoint) end;imgui.PushStyleColor(imgui.Col.Text,ui.accent());imgui.TextUnformatted(number);imgui.PopStyleColor();if uiFonts.rulePoint then imgui.PopFont() end
   -- Номер пункта выделен цветом; основной текст остаётся контрастным.
   imgui.SameLine();imgui.BeginGroup();if uiFonts.ruleBody then imgui.PushFont(uiFonts.ruleBody) end;ui.wrapped(body,ui.text);if uiFonts.ruleBody then imgui.PopFont() end;imgui.EndGroup()
  else ui.wrapped(block.text,ui.text) end
  imgui.Spacing()
 else
  if uiFonts.ruleBody then imgui.PushFont(uiFonts.ruleBody) end;ui.wrapped(block.text,ui.text);if uiFonts.ruleBody then imgui.PopFont() end;imgui.Spacing()
 end
 if not noBookmark and suite.jumpUrl==item.url and suite.jumpParagraph and (block.text==suite.jumpParagraph or (block.scopeText and block.scopeText==suite.jumpParagraph) or block.text:find(suite.jumpParagraph:sub(1,100),1,true)) then imgui.SetScrollHereY(.10);suite.didRuleJump=true;suite.jumpParagraph=nil;suite.jumpUrl=nil end
 imgui.PopID()
end
function suite.bookmarksUi()
 local visible={};for _,b in ipairs(suite.data.bookmarks) do if ui.documentVisible({title=b.title,url=b.url}) then visible[#visible+1]=b end end
 suite.startPane('bookmarks')
 if not suite.byId(visible,suite.selectedBookmark) then suite.selectedBookmark=(visible[1] or {}).id end
 for _,b in ipairs(visible) do if imgui.Selectable(suite.short(b.scopeTitle or b.title,26)..'##'..b.id,suite.selectedBookmark==b.id) then suite.selectedBookmark=b.id end end
 if #visible==0 then ui.small('Сохрани целый документ или главу кнопкой со звездой.') end
 suite.nextPane('bookmarks');local b,index=suite.byId(suite.data.bookmarks,suite.selectedBookmark)
 if b and ui.documentVisible({title=b.title,url=b.url}) then
  ui.heading(b.scopeTitle or b.title);ui.small(b.kind=='document' and 'Документ целиком' or b.kind=='section' and 'Раздел целиком' or 'Сохранённый пункт')
  if ui.primary('Открыть оригинал',0,34) then suite.openRule(b.url,b.kind=='document' and nil or b.text) end
  imgui.SameLine();if ui.m3.smallButton('Удалить##bookmark') then table.remove(suite.data.bookmarks,index);suite.selectedBookmark=nil;suite.dirty() end
  suite.input(b.id..'_note','Моя заметка',b,'note',2048,85)
  imgui.Separator();suite.ruleNumber=0
  for _,block in ipairs(ruleBlocks(b.text)) do suite.ruleParagraph({url=b.url,title=b.title,text=b.text},block,true) end
 end
 imgui.EndChild()
end
function ui.workspace()
 if workspaceChoice<0 then
  local entries={{'Избранное','Сохранённые документы и главы',fa.ICON_FA_STAR,1},{'Заметки и задачи','Личные записи и план на день',fa.ICON_FA_EDIT,2},{'Напоминания','Независимые таймеры для твоих дел',fa.ICON_FA_BELL,3},{'Журнал смены','События, время работы и отчёт',fa.ICON_FA_CLIPBOARD_LIST,4}}
  local cols,width=ui.columns(260,2)
  for i,e in ipairs(entries) do if (i-1)%cols~=0 then imgui.SameLine() end;ui.m3.tile('organizer_'..i,e[1],e[2],e[3],width,112,function()workspaceChoice=e[4]end) end
  return
 end
 if ui.m3.button(fa.ICON_FA_ARROW_LEFT..'  Назад к органайзеру',imgui.ImVec2(0,34)) then workspaceChoice=-1;return end
 imgui.Spacing()
 if workspaceChoice==0 then ui.rules() elseif workspaceChoice==1 then suite.bookmarksUi() elseif workspaceChoice==2 then ui.notebook() elseif workspaceChoice==3 then ui.reminders() else suite.journalUi() end
end
suite.anti={root=getGameDirectory(),payload=getWorkingDirectory()..'\\resource\\flin_nova\\native\\anti_afk.bin'}
pcall(ffi.cdef,'unsigned long __stdcall GetCurrentProcessId(void);')
suite.anti.pid=0;pcall(function()suite.anti.pid=tonumber(ffi.C.GetCurrentProcessId())end)
if cfg.main.anti_afk_enabled==nil then
 cfg.main.anti_afk_enabled=doesFileExist(suite.anti.root..'\\#AntiAFK_2.1_byAIR.asi')
 local f=io.open(suite.anti.root..'\\AntiAFK_2.1_byAIR.json','rb');if f then local raw=f:read('*a');f:close();local ok,data=pcall(decodeJson,raw);if ok and type(data)=='table' and data.AFKMode==false then cfg.main.anti_afk_enabled=false end end
end
suite.anti.enabled=new.bool(cfg.main.anti_afk_enabled==true)
function suite.anti.apply(enabled)
 local a=suite.anti;local live=a.root..'\\#AntiAFK_2.1_byAIR.asi';local disabled=live..'.nova-disabled';local created=false
 local function fail(text)if created and doesFileExist(live) and not doesFileExist(disabled) then os.rename(live,disabled) end;toast(text);return false end
 if enabled and not doesFileExist(live) then
  if doesFileExist(disabled) then local ok=os.rename(disabled,live);if not ok then toast('Не удалось включить ASI. Закрой игру и повтори.');return false end
  else
   local f=io.open(a.payload,'rb');if not f then toast('Не найден ресурс AntiAFK. Установи полный архив NOVA.');return false end
   local data=f:read('*a');f:close();if data:sub(1,2)~='MZ' then toast('Повреждён ресурс AntiAFK');return false end
   local out=io.open(live,'wb');if not out then toast('Не удалось записать ASI в папку игры');return false end;out:write(data);out:close()
  end
  created=true
 end
 local config=a.root..'\\AntiAFK_2.1_byAIR.json';local data={AFKMode=enabled,DontSetCursor=true}
 local f=io.open(config,'rb');if f then local raw=f:read('*a');f:close();local ok,value=pcall(decodeJson,raw);if ok and type(value)=='table' then data=value;data.AFKMode=enabled end end
 local ok,json=pcall(encodeJson,data);if not ok then return fail('Не удалось сохранить AntiAFK') end
 f=io.open(config,'wb');if not f then return fail('Не удалось записать конфиг AntiAFK') end;f:write(json);f:close()
 if not enabled and doesFileExist(live) and not doesFileExist(disabled) then os.rename(live,disabled) end
 cfg.main.anti_afk_enabled=enabled;cfg.main.anti_afk_changed_pid=a.pid;saveConfig()
 toast('AntiAFK: настройка сохранена. Полностью перезапусти игру.');return true
end
function suite.gameSettingsUi()
 ui.heading('Анти-АФК');ui.small('AntiAFK 2.1 by AIR · приложенный тобой ASI-модуль')
 if imgui.Checkbox('Включить AntiAFK',suite.anti.enabled) then if not suite.anti.apply(suite.anti.enabled[0]) then suite.anti.enabled[0]=cfg.main.anti_afk_enabled==true end end
 ui.wrapped('Включение и выключение применяются после полного закрытия и нового запуска GTA. Переподключения /rec и Ctrl+R недостаточно.',ui.accent())
 if tonumber(cfg.main.anti_afk_changed_pid)==suite.anti.pid and suite.anti.pid~=0 then ui.small('Ожидается полный перезапуск игры.') end
end
function suite.settingsUi()
 suite.settingsChoice=hubTabs('personal_10',{fa.ICON_FA_LAYER_GROUP..'  Профили',fa.ICON_FA_COMMENT..'  Чат',fa.ICON_FA_CHART_BAR..'  Статистика',fa.ICON_FA_CLOCK..'  Часы',fa.ICON_FA_PALETTE..'  Тема',fa.ICON_FA_GAMEPAD..'  Игра'},suite.settingsChoice or 0)
 if suite.settingsChoice==0 then suite.profilesUi() elseif suite.settingsChoice==1 then suite.chatUi() elseif suite.settingsChoice==2 then suite.hudUi() elseif suite.settingsChoice==3 then suite.m3Clock() elseif suite.settingsChoice==4 then ui.appearance()elseif suite.settingsChoice==5 then suite.gameSettingsUi()else suite.updater.ui()end
end
ui.m3.dashboard=ui.home
function ui.home()
 ui.m3.homeChoice=hubTabs('home_10',{fa.ICON_FA_HOME..'  Обзор',fa.ICON_FA_TERMINAL..'  Команды',fa.ICON_FA_INFO_CIRCLE..'  О проекте'},ui.m3.homeChoice or 0)
 if ui.m3.homeChoice==0 then ui.m3.dashboard() elseif ui.m3.homeChoice==1 then ui.catalog() else ui.about() end
end
function ui.appearance()
 ui.card('appearance_palette_10',0,244,fa.ICON_FA_PALETTE..'  Палитра интерфейса','Цвет применяется ко всем поверхностям, шапке и элементам управления.')
 local cols,width=ui.columns(135,3)
 for i,p in ipairs(palettes) do
  if (i-1)%cols~=0 then imgui.SameLine() end
  imgui.PushStyleColor(imgui.Col.Button,imgui.ImVec4(p[2]*.24+.06,p[3]*.24+.06,p[4]*.24+.06,1))
  imgui.PushStyleColor(imgui.Col.ButtonHovered,imgui.ImVec4(p[2]*.38+.08,p[3]*.38+.08,p[4]*.38+.08,1))
  if ui.m3.button(fa.ICON_FA_CIRCLE..'  '..p[1]..'##preset10_'..i,imgui.ImVec2(width,30)) then usePalette(p) end
  imgui.PopStyleColor(2)
 end
 ui.field('Свой акцент',function()if imgui.ColorEdit3('##accent10',accent) then cfg.main.accent_r=accent[0];cfg.main.accent_g=accent[1];cfg.main.accent_b=accent[2];saveConfig();style() end end)
 ui.field('Непрозрачность',function()if imgui.SliderFloat('##alpha10',alpha,.55,1,'%.2f') then cfg.main.alpha=alpha[0];saveConfig();style() end end)
 local animations=new.bool(cfg.main.animations~=false);if imgui.Checkbox('Плавные переходы и наведение',animations) then cfg.main.animations=animations[0];saveConfig() end
 ui.endcard()
 ui.card('appearance_open_10',0,280,fa.ICON_FA_KEYBOARD..'  Открытие и управление')
 ui.field('Команда без /',function()imgui.InputText('##open_cmd10',openCmdBuf,ffi.sizeof(openCmdBuf))end)
 if ui.m3.button(fa.ICON_FA_CHECK..'  Применить##open10',imgui.ImVec2(0,30)) then
  local name=str(openCmdBuf):lower():gsub('[^%w_]','');local reserved=name=='rec' or name=='flinrc' or name=='ctime'
  for i=1,8 do if cfg.binds['alias'..i]==name then reserved=true end end
  if reserved then toast('Это имя уже используется') elseif setOpenCommand(name) then saveConfig();toast('Команда сохранена') else toast('Введи имя команды') end
 end
 imgui.SameLine();if ui.m3.button(fa.ICON_FA_KEYBOARD..'  '..ui.key(cfg.main.open_key)..'##key10') then capture={kind='open',index=0} end
 if capture.kind=='open' then ui.small('Нажми новую клавишу · Esc — отмена') end
 local collapsed=new.bool(cfg.main.sidebar_collapsed==true);if imgui.Checkbox('Боковая панель: только иконки',collapsed) then cfg.main.sidebar_collapsed=collapsed[0];saveConfig() end
 if imgui.Checkbox('Исправлять раскладку команд',ruLayoutEnabled) then cfg.main.ru_layout=ruLayoutEnabled[0];saveConfig() end
 ui.small('Имя команды переводится в английскую раскладку, параметры сохраняются.')
 ui.endcard()
end

ui.m3.editorSelection={}
function ui.m3.wheelCanvas(page,layout,width,height)
 local pos=imgui.GetCursorScreenPos();local clicked=imgui.InvisibleButton('##nova_wheel_preview',imgui.ImVec2(width,height))
 local cx,cy=pos.x+width/2,pos.y+height/2;local radius=math.min(135,width*.46,height*.44);local inner=radius*.39
 local count=#layout+(page=='org' and 1 or 0);local key=suite.layoutKey(page)
 local selected=ui.m3.editorSelection[key]
 if not suite.byId(layout,selected) then selected=(layout[1] or {}).id;ui.m3.editorSelection[key]=selected end
 local draw=imgui.GetWindowDrawList();local hovered=0
 if count>0 then
  local step=math.pi*2/count;local start=-math.pi/2-step/2;local mouse=imgui.GetMousePos();local dx,dy=mouse.x-cx,mouse.y-cy;local distance=math.sqrt(dx*dx+dy*dy)
  if imgui.IsItemHovered() and distance>=inner and distance<=radius then
   local angle=math.atan2 and math.atan2(dy,dx) or math.atan(dy,dx);hovered=math.floor(((angle-start)%(math.pi*2))/step)+1
  end
  local cacheKey=table.concat({cx,cy,radius,count},':')
  if not ui.m3.editorGeometry or ui.m3.editorGeometry.key~=cacheKey then
   local geometry={key=cacheKey,items={}}
   for i=1,count do
    local points={};local slices=math.max(12,math.ceil(100/count));local gap=.025
    for j=0,slices-1 do local a=start+(i-1)*step+gap+(step-2*gap)*j/slices;local b=start+(i-1)*step+gap+(step-2*gap)*(j+1)/slices;points[#points+1]=wheel.quad(cx,cy,inner,radius,a,b) end
    geometry.items[i]=points
   end
   ui.m3.editorGeometry=geometry
  end
  for i=1,count do
   local a=layout[i];local active=a and a.id==selected
   local color=active and ui.m3.tonal(true) or hovered==i and ui.m3.high or (a and a.enabled==false) and ui.m3.low or ui.m3.container
   wheel.drawBand(draw,ui.m3.editorGeometry.items[i],ui.m3.color(color))
   local angle=start+(i-.5)*step;local middle=(radius+inner)/2;local x,y=cx+math.cos(angle)*middle,cy+math.sin(angle)*middle
   local icon=a and wheel.iconFor(a) or fa.ICON_FA_ID_CARD
   local slot=math.max(34,math.min(88,(radius-inner)*.88,2*middle*math.sin(step/2)*.78))
   local labelFont=uiFonts.small or imgui.GetFont();local size=labelFont.FontSize or 11
   ui.m3.centered(draw,x,y-22,icon,uiFonts.title or uiFonts.body,18,slot,active and ui.accent() or ui.text)
   for row,line in ipairs(ui.m3.sectorLabel(a and a.title or 'Гражданские',labelFont,slot))do ui.m3.centered(draw,x,y+2+(row-1)*(size+2),line,labelFont,size,slot)end
   if hovered==i then ui.m3.tooltip(a and a.title or 'Гражданские действия')end
   if clicked and hovered==i then if a then ui.m3.editorSelection[key]=a.id else suite.wheelPage=0 end end
  end
 end
 draw:AddCircleFilled(imgui.ImVec2(cx,cy),inner-2,ui.m3.color(ui.m3.low),64)
 ui.m3.centered(draw,cx,cy-14,'РЕДАКТОР',uiFonts.small,11,inner*2-16,ui.accent())
 ui.m3.centered(draw,cx,cy+5,tostring(#layout)..' секторов',uiFonts.small,10,inner*2-16,ui.muted)
end
function ui.m3.sectorFields(page,layout)
 local key=suite.layoutKey(page);local action,index=suite.byId(layout,ui.m3.editorSelection[key])
 if not action then ui.small('Добавь сектор или выбери его в круге.');return end
 if ui.m3.iconPicker and ui.m3.iconPicker.id~=action.id then ui.m3.iconPicker=nil end
 if ui.m3.iconPicker then ui.m3.iconPickerUi(action);return end
 imgui.PushIDStr('edit_'..action.id);ui.heading(action.title or 'Сектор');suite.toggle('Показывать сектор',action,'enabled')
 if ui.m3.button(wheel.iconFor(action)..'  Выбрать иконку',imgui.ImVec2(-1,32))then ui.m3.openIconPicker(action)end
 suite.input(action.id..'_title','Название',action,'title',192)
 suite.input(action.id..'_template','Команда с подстановками',action,'template',512)
 ui.m3.tokensHelpButton('sector_'..action.id)
 local options={none='Без ввода',money='Сумма',price='Цена',params='Произвольные параметры',order={'none','money','price','params'}}
 local value=suite.choose('##sector_type',action.input or 'none',options);if value~=action.input then action.input=value;suite.dirty() end
 if page=='org' then ui.small('Минимальный ранг');local rank=new.int(tonumber(action.rank) or 0);imgui.SetNextItemWidth(-1);if imgui.SliderInt('##sector_rank',rank,0,10) then action.rank=rank[0];suite.dirty() end end
 if ui.m3.button(fa.ICON_FA_ARROW_LEFT..'  Раньше',imgui.ImVec2(0,32)) and index>1 then layout[index],layout[index-1]=layout[index-1],layout[index];suite.dirty() end
 imgui.SameLine();if ui.m3.button('Позже  '..fa.ICON_FA_ARROW_RIGHT,imgui.ImVec2(0,32)) and index<#layout then layout[index],layout[index+1]=layout[index+1],layout[index];suite.dirty() end
 imgui.Spacing();if ui.m3.button(fa.ICON_FA_TRASH..'  Удалить сектор',imgui.ImVec2(0,32)) then table.remove(layout,index);ui.m3.editorSelection[key]=(layout[1] or {}).id;suite.dirty() end
 imgui.PopID()
end
function ui.wheelSettings()
 if (suite.wheelChoice or 0)==0 then
  if ui.primary(fa.ICON_FA_EDIT..'  Редактор секторов и иконок',0,32)then suite.wheelChoice=1;ui.m3.iconPicker=nil;return end
  imgui.Spacing();suite.oldWheelSettings();return
 end
 if ui.m3.button(fa.ICON_FA_ARROW_LEFT..'  К настройкам кругового меню##wheel_back',imgui.ImVec2(0,30))then suite.wheelChoice=0;ui.m3.iconPicker=nil;return end
 if org.id~=0 then suite.wheelPage=hubTabs('wheel_kind_12',{fa.ICON_FA_USER..'  Гражданские',fa.ICON_FA_BUILDING..'  Моя организация'},suite.wheelPage or 0) else suite.wheelPage=0 end
 local page=suite.wheelPage==1 and 'org' or 'civil';local layout=suite.layout(page);local limit=page=='org' and 7 or 8
 ui.small('Нажми на сектор круга, чтобы изменить его. Предпросмотр не отправляет команды.')
 local avail=imgui.GetContentRegionAvail().x;local wide=avail>=700;local previewWidth=wide and math.min(340,math.floor(avail*.43)) or avail
 local panelHeight=math.max(390,imgui.GetContentRegionAvail().y-4)
 if wide then imgui.BeginChild('wheel_preview_12',imgui.ImVec2(previewWidth,panelHeight),false) end
 local canvasWidth=imgui.GetContentRegionAvail().x
 ui.m3.wheelCanvas(page,layout,canvasWidth,math.min(310,canvasWidth*.95))
 if #layout<limit and ui.primary('+ Добавить сектор',-1,34) then
  local action={id=suite.id('sector'),title='Новое действие',template='/pass {id}',enabled=true,input='none',rank=0};layout[#layout+1]=action;ui.m3.editorSelection[suite.layoutKey(page)]=action.id;suite.dirty()
 end
 if ui.m3.button(fa.ICON_FA_UNDO..'  Стандартный набор',imgui.ImVec2(-1,32)) then suite.data.layouts[suite.layoutKey(page)]=suite.defaultLayout(page);ui.m3.editorSelection[suite.layoutKey(page)]=nil;ui.m3.iconPicker=nil;suite.dirty() end
 if wide then imgui.EndChild();imgui.SameLine();imgui.BeginChild('wheel_details_12',imgui.ImVec2(0,panelHeight),false) end
 ui.m3.sectorFields(page,layout)
 if wide then imgui.EndChild() end
end


end
do
-- Плавающая статистика. Блоки независимы; игровые данные читаются без команд серверу.
suite.stats={values={},lastTick=nil,connected=false,selected=nil}
local st=suite.stats
st.kinds={
 {id='session',title='Онлайн за сессию',icon=fa.ICON_FA_CLOCK,sample='01:24:43'},
 {id='day',title='Онлайн за день',icon=fa.ICON_FA_CALENDAR_DAY,sample='02:14:00'},
 {id='fps',title='FPS',icon=fa.ICON_FA_TACHOMETER_ALT,sample='144'},
 {id='ping',title='Пинг',icon=fa.ICON_FA_SIGNAL,sample='52 мс'},
 {id='organization',title='Организация',icon=fa.ICON_FA_BUILDING,sample='Полиция [LS]'},
 {id='level',title='Уровень',icon=fa.ICON_FA_LAYER_GROUP,sample='24'},
 {id='health',title='Здоровье',icon=fa.ICON_FA_HEART,sample='100'},
 {id='armour',title='Броня',icon=fa.ICON_FA_SHIELD_ALT,sample='75'},
 {id='money',title='Наличные',icon=fa.ICON_FA_WALLET,sample='21 761 875 $'},
 {id='players',title='Игроков онлайн',icon=fa.ICON_FA_USERS,sample='482'},
 {id='nickname',title='Персонаж',icon=fa.ICON_FA_USER,sample='Air Brake · ID 12'},
 {id='clock',title='Время',icon=fa.ICON_FA_CLOCK,sample='23:45:12'},
 {id='rank',title='Ранг и форма',icon=fa.ICON_FA_ID_BADGE,sample='Ранг 10 · на службе'},
 {id='shift',title='Текущая смена',icon=fa.ICON_FA_CLIPBOARD_LIST,sample='00:35:10'},
 {id='scenario',title='РП-сценарий',icon=fa.ICON_FA_LIST_OL,sample='Обыск · 2 / 4'},
 {id='timers',title='Напоминания',icon=fa.ICON_FA_BELL,sample='Перерыв · 05:00'}
}
function st.kind(id)for _,k in ipairs(st.kinds)do if k.id==id then return k end end;return st.kinds[1]end
function st.clamp(n,low,high)n=tonumber(n) or low;return math.max(low,math.min(high,n))end
function st.duration(seconds)
 seconds=math.max(0,math.floor(tonumber(seconds) or 0));return string.format('%02d:%02d:%02d',math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
end
function st.number(number)
 local s=tostring(math.floor(tonumber(number) or 0));local sign=s:sub(1,1)=='-' and '-' or '';s=s:gsub('^-','');local out=s:reverse():gsub('(%d%d%d)','%1 '):reverse():gsub('^ ','');return sign..out
end
function st.defaults()
 local function b(id,kind,x,y,w,h,size)return {id=id,kind=kind,x=x,y=y,w=w,h=h,font=size or 19,enabled=true,showLabel=true,showIcon=true,title=''}end
 return {
  b('hud_session','session',1626,290,270,70,23),b('hud_day','day',1626,368,270,64,21),
  b('hud_fps','fps',1626,440,131,62),b('hud_ping','ping',1765,440,131,62),
  b('hud_org','organization',1626,510,270,64,16),b('hud_level','level',1626,582,270,62,20)
 }
end
function st.init()
 local h=suite.data.hud
 if h.version~=2 then
  h.blocks=st.defaults();h.version=2;h.refW=1920;h.refH=1080;h.scale=1;h.opacity=h.alpha or .88;h.radius=12;h.spacing=8;h.theme=true;h.border=true;h.labels=true
  h.background={.045,.052,.075};h.foreground={.94,.95,.98};h.accent={.69,.61,1};h.grid=true;h.gridSize=8;h.showInMenu=false;h.hideInChat=false
  suite.dirty()
 end
 h.blocks=type(h.blocks)=='table' and h.blocks or st.defaults();h.refW=st.clamp(h.refW,400,16000);h.refH=st.clamp(h.refH,300,16000)
 h.scale=st.clamp(h.scale or 1,.65,1.5);h.opacity=st.clamp(h.opacity or .88,0,1);h.radius=st.clamp(h.radius or 12,0,30)
 h.background=h.background or {.045,.052,.075};h.foreground=h.foreground or {.94,.95,.98};h.accent=h.accent or {.69,.61,1}
 h.online=type(h.online)=='table' and h.online or {}
 for i,b in ipairs(h.blocks) do b.id=b.id or suite.id('hud');b.kind=st.kind(b.kind).id;b.w=st.clamp(b.w or 270,100,600);b.h=st.clamp(b.h or 64,40,220);b.font=st.clamp(b.font or 19,12,32);b.x=tonumber(b.x) or 24;b.y=tonumber(b.y) or i*74 end
 return h
end
st.init()
function st.metric(kind)
 if kind=='fps' then local fps=tonumber(imgui.GetIO().Framerate);return fps and fps>0 and tostring(math.floor(fps+.5)) or '—' end
 if kind=='clock' then return os.date('%H:%M:%S') end
 return st.values[kind] or '—'
end
function st.read(fn,...)
 if type(fn)~='function' then return nil end;local ok,value=pcall(fn,...);if ok then return value end
end
function st.tick()
 local now=os.time();if st.lastTick==now then return end
 local dt=st.lastTick and math.max(0,math.min(5,now-st.lastTick)) or 0;st.lastTick=now
 local h=suite.data.hud;local connected=sampGetGamestate()==3
 if not connected then
  st.connected=false;st.account=nil;h.runtime=nil;st.values={organization=orgNames[org.id] or 'Гражданский',session=st.duration(0),day=st.duration(0)};return
 end
 local ok,id=sampGetPlayerIdByCharHandle(PLAYER_PED);if not ok then return end
 local account=suite.account();local date=os.date('%Y-%m-%d');local record=h.online[account]
 if type(record)~='table' or record.date~=date then record={date=date,seconds=0};h.online[account]=record;dt=0;suite.dirty() end
 local runtime=h.runtime
 if not st.connected or st.account~=account then
  local same=suite.anti.pid~=0 and type(runtime)=='table' and runtime.account==account and runtime.pid==suite.anti.pid and now-(tonumber(runtime.at) or 0)<=5
  st.session=same and tonumber(runtime.seconds) or 0;dt=0;st.account=account;st.connected=true
 end
 st.session=(st.session or 0)+dt;record.seconds=(tonumber(record.seconds) or 0)+dt
 h.runtime={account=account,pid=suite.anti.pid,at=now,seconds=st.session}
 st.values.session=st.duration(st.session);st.values.day=st.duration(record.seconds)
 st.values.ping=tostring(st.read(sampGetPlayerPing,id) or '—')..' мс'
 local level=st.read(sampGetPlayerScore,id);st.values.level=level and tostring(level) or '—'
 st.values.organization=orgNames[org.id] or 'Гражданский'
 st.values.rank=org.id==0 and 'Гражданский' or ((org.rank>0 and ('Ранг '..org.rank) or 'Ранг не выбран')..' · '..(wheel.inUniform() and 'на службе' or 'без формы'))
 st.values.nickname=suite.selfName()..' · ID '..id
 st.values.players=tostring(st.read(sampGetPlayerCount,false) or '—')
 if doesCharExist(PLAYER_PED) then
  st.values.health=tostring(st.read(getCharHealth,PLAYER_PED) or '—');st.values.armour=tostring(st.read(getCharArmour,PLAYER_PED) or '—')
  local money=st.read(getPlayerMoney,PLAYER_HANDLE);st.values.money=money and (st.number(money)..' $') or '—'
 end
 st.values.shift=suite.data.journal.active and st.duration(now-suite.data.journal.active.started) or 'Не начата'
 st.values.scenario=suite.task and (suite.task.title..' · '..suite.task.index..' / '..suite.task.total) or 'Нет активного'
 local nextTimer
 for _,r in ipairs(reminderSlots) do if r.running and (not nextTimer or r.ends<nextTimer.ends) then nextTimer=r end end
 st.values.timers=nextTimer and (str(nextTimer.title)..' · '..st.duration(nextTimer.ends-now)) or 'Нет активных'
 if not st.lastSave or now-st.lastSave>=30 then st.lastSave=now;suite.dirty() end
end
local beforeStatsTick=suite.tick
function suite.tick()beforeStatsTick();st.tick()end
function st.rect(b,size)
 local h=suite.data.hud;local scale=h.scale;local width=math.min(size.x,math.floor(b.w*scale));local height=math.min(size.y,math.floor(b.h*scale))
 return {x=st.clamp(b.x/h.refW*size.x,0,math.max(0,size.x-width)),y=st.clamp(b.y/h.refH*size.y,0,math.max(0,size.y-height)),w=width,h=height}
end
function st.place(b,x,y,size)
 local h=suite.data.hud;local r=st.rect(b,size)
 if h.grid~=false then local step=tonumber(h.gridSize) or 8;x=math.floor(x/step+.5)*step;y=math.floor(y/step+.5)*step end
 b.x=st.clamp(x,0,math.max(0,size.x-r.w))/size.x*h.refW;b.y=st.clamp(y,0,math.max(0,size.y-r.h))/size.y*h.refH
end
function st.resize(b,width,height,size)
 local h=suite.data.hud;local r=st.rect(b,size);local scale=h.scale
 if h.grid~=false then local step=tonumber(h.gridSize)or 8;width=math.floor(width/step+.5)*step;height=math.floor(height/step+.5)*step end
 b.w=st.clamp(width/scale,100,math.max(100,math.min(600,(size.x-r.x)/scale)))
 b.h=st.clamp(height/scale,40,math.max(40,math.min(220,(size.y-r.y)/scale)))
end
function st.add(kind)
 local h=st.init();if #h.blocks>=20 then toast('Доступно до 20 блоков');return end
 local b={id=suite.id('hud'),kind=st.kind(kind).id,x=24+(#h.blocks%4)*18,y=150+(#h.blocks%5)*28,w=270,h=66,font=20,enabled=true,showLabel=true,showIcon=true,title=''}
 h.blocks[#h.blocks+1]=b;st.selected=b.id;suite.dirty();return b
end
function st.remove(id)
 for i,b in ipairs(suite.data.hud.blocks)do if b.id==id then table.remove(suite.data.hud.blocks,i);if st.drag and st.drag.id==id then st.drag=nil end;if st.resizing and st.resizing.id==id then st.resizing=nil end;st.selected=nil;suite.dirty();return true end end
end
function st.beginEdit()
 st.origin=suite.copy(suite.data.hud);suite.data.hud.enabled=true;suite.hudMoving=true;open[0]=false;st.drag=nil;st.resizing=nil
end
function st.finish(save)
 if not save and st.origin then
  -- Счётчики онлайна сохраняются даже при отмене редактирования оформления.
  local online=suite.data.hud.online;local runtime=suite.data.hud.runtime;suite.data.hud=st.origin;suite.data.hud.online=online;suite.data.hud.runtime=runtime
 end
 st.origin=nil;st.drag=nil;st.resizing=nil;suite.hudMoving=false;open[0]=true;activeTab[0]=13;suite.settingsChoice=2;suite.dirty()
end
function st.visible()
 local h=suite.data.hud
 return h.enabled and (suite.hudMoving or sampGetGamestate()==3) and not ctimeMoveMode and not suite.searchOpen and not wheel.visible and not wheel.input and (suite.hudMoving or ((not open[0] or h.showInMenu) and (not h.hideInChat or not sampIsChatInputActive())))
end
function st.palette()
 local h=suite.data.hud
 local bg=h.theme~=false and ui.m3.surface or imgui.ImVec4(h.background[1],h.background[2],h.background[3],1)
 local ac=h.theme~=false and ui.accent() or imgui.ImVec4(h.accent[1],h.accent[2],h.accent[3],1)
 return imgui.ImVec4(bg.x,bg.y,bg.z,h.opacity),ac,imgui.ImVec4(h.foreground[1],h.foreground[2],h.foreground[3],1)
end
function st.drawBlock(b,size)
 local h=suite.data.hud;local edit=suite.hudMoving;local r=st.rect(b,size);local bg,ac,fg=st.palette()
 if b.customColor and type(b.color)=='table' then fg=imgui.ImVec4(b.color[1],b.color[2],b.color[3],1) end
 imgui.SetNextWindowPos(imgui.ImVec2(r.x,r.y),imgui.Cond.Always);imgui.SetNextWindowSize(imgui.ImVec2(r.w,r.h),imgui.Cond.Always)
 local flags=imgui.WindowFlags.NoTitleBar+imgui.WindowFlags.NoResize+imgui.WindowFlags.NoCollapse+imgui.WindowFlags.NoSavedSettings+imgui.WindowFlags.NoScrollbar+imgui.WindowFlags.NoScrollWithMouse+imgui.WindowFlags.NoMove+imgui.WindowFlags.NoBackground
 if not edit then flags=flags+imgui.WindowFlags.NoInputs end
 imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(0,0))
 imgui.Begin('##nova_stat_'..b.id,nil,flags)
 local draw=imgui.GetWindowDrawList();local pos=imgui.GetWindowPos();local endPos=imgui.ImVec2(pos.x+r.w,pos.y+r.h);local radius=math.min(h.radius*h.scale,r.h/2)
 draw:AddRectFilled(pos,endPos,ui.m3.color(bg),radius)
 if h.border~=false or (edit and st.selected==b.id) then draw:AddRect(pos,endPos,ui.m3.color(imgui.ImVec4(ac.x,ac.y,ac.z,edit and st.selected==b.id and .95 or .28)),radius,15,edit and st.selected==b.id and 1.8 or 1) end
 imgui.SetCursorPos(imgui.ImVec2(0,0));imgui.InvisibleButton('##move_stat_'..b.id,imgui.ImVec2(r.w,r.h))
 local mouse=imgui.GetMousePos();local corner=edit and imgui.IsItemHovered() and mouse.x>=r.x+r.w-18 and mouse.y>=r.y+r.h-18
 if edit then
  local p=imgui.ImVec2(pos.x+r.w-6,pos.y+r.h-6)
  draw:AddLine(imgui.ImVec2(p.x-9,p.y),imgui.ImVec2(p.x,p.y-9),ui.m3.color(ac),1.5)
  draw:AddLine(imgui.ImVec2(p.x-4,p.y),imgui.ImVec2(p.x,p.y-4),ui.m3.color(ac),1.5)
 end
 if corner or (st.resizing and st.resizing.id==b.id)then imgui.SetMouseCursor(imgui.lib.ImGuiMouseCursor_ResizeNWSE)end
 if edit and imgui.IsItemHovered() and imgui.IsMouseClicked(0)then
  st.selected=b.id
  if corner then st.drag=nil;st.resizing={id=b.id,x=mouse.x,y=mouse.y,w=r.w,h=r.h}
  else st.resizing=nil;st.drag={id=b.id,dx=mouse.x-r.x,dy=mouse.y-r.y}end
 end
 if edit and st.resizing and st.resizing.id==b.id then
  if imgui.IsMouseDown(0)then st.resize(b,st.resizing.w+mouse.x-st.resizing.x,st.resizing.h+mouse.y-st.resizing.y,size)
  else st.resizing=nil;suite.dirty()end
 end
 if edit and st.drag and st.drag.id==b.id then
  if imgui.IsMouseDown(0) then local mouse=imgui.GetMousePos();st.place(b,mouse.x-st.drag.dx,mouse.y-st.drag.dy,size)
  else st.drag=nil;suite.dirty() end
 end
 local padding=12*h.scale;local fontSize=b.font*h.scale;local showLabel=h.labels~=false and b.showLabel~=false
 local label=(b.title and b.title~='') and b.title or st.kind(b.kind).title
 local value=st.metric(b.kind);local icon=b.showIcon~=false and st.kind(b.kind).icon or ''
 local x=pos.x+padding;local textW=math.max(30,r.w-padding*2)
 draw:PushClipRect(imgui.ImVec2(x,pos.y+2),imgui.ImVec2(pos.x+r.w-padding,pos.y+r.h-2),true)
 if showLabel then
  local labelText=icon~='' and (icon..'  '..label) or label
  ui.m3.textAt(draw,x,pos.y+9*h.scale,labelText,ac,uiFonts.statsLabel,11*h.scale)
 end
 local valueFont=uiFonts.statsValue or uiFonts.heading or imgui.GetFont();local measureSize=valueFont.FontSize or 24
 local displayValue=(not showLabel and icon~='' and (icon..'  ') or '')..value
 imgui.PushFont(valueFont);local measured=imgui.CalcTextSize(displayValue).x;imgui.PopFont()
 if measured>0 then fontSize=math.min(fontSize,textW/measured*measureSize) end
 fontSize=math.max(8,math.min(fontSize,(r.h-(showLabel and 28 or 10)*h.scale)))
 local y=showLabel and pos.y+28*h.scale or pos.y+(r.h-fontSize)/2
 ui.m3.textAt(draw,x,y,displayValue,fg,valueFont,fontSize)
 draw:PopClipRect();imgui.End();imgui.PopStyleVar()
end
function st.toolbar()
 local size=imgui.GetIO().DisplaySize
 imgui.SetNextWindowPos(imgui.ImVec2(size.x/2,18),imgui.Cond.Always,imgui.ImVec2(.5,0));imgui.SetNextWindowSize(imgui.ImVec2(math.min(610,size.x-24),0),imgui.Cond.Always)
 imgui.Begin('Настройка статистики##nova_stats_edit',nil,imgui.WindowFlags.NoTitleBar+imgui.WindowFlags.NoResize+imgui.WindowFlags.AlwaysAutoResize+imgui.WindowFlags.NoSavedSettings)
 ui.heading(fa.ICON_FA_ARROWS_ALT..'  Настройка блоков');ui.small('Перетаскивай блоки; нижний правый угол меняет размер. Esc — отмена.')
 if ui.primary(fa.ICON_FA_CHECK..'  Готово',0,30) then st.finish(true) end
 imgui.SameLine();if ui.m3.button(fa.ICON_FA_UNDO..'  Отмена',imgui.ImVec2(0,30)) then st.finish(false) end
 imgui.SameLine();imgui.SetNextItemWidth(150)
 if imgui.BeginCombo('##hud_add_toolbar',fa.ICON_FA_PLUS..'  Добавить блок') then for _,kind in ipairs(st.kinds)do if imgui.Selectable(kind.icon..'  '..kind.title,false)then st.add(kind.id)end end;imgui.EndCombo() end
 if st.selected then imgui.SameLine();if ui.m3.button(fa.ICON_FA_TRASH_ALT..'##hud_remove_toolbar',imgui.ImVec2(30,30))then st.remove(st.selected)end end
 local selected=suite.byId(suite.data.hud.blocks,st.selected)
 if selected then
  imgui.Separator();ui.small('Выбран: '..st.kind(selected.kind).title)
  st.slider('##live_width','Ширина блока',selected,'w',100,600,true)
  st.slider('##live_height','Высота блока',selected,'h',40,220,true)
  st.slider('##live_font','Размер текста',selected,'font',12,32,true)
 end
 imgui.End()
end
function st.draw()
 local size=imgui.GetIO().DisplaySize
 for _,b in ipairs(suite.data.hud.blocks) do if b.enabled~=false then st.drawBlock(b,size) end end
 if suite.hudMoving then st.toolbar() end
end
function st.slider(id,title,obj,key,min,max,integer)
 local value=integer and new.int(obj[key]) or new.float(obj[key]);ui.small(title);imgui.SetNextItemWidth(-1)
 local changed;if integer then changed=imgui.SliderInt(id,value,min,max) else changed=imgui.SliderFloat(id,value,min,max,'%.2f') end
 if changed then obj[key]=value[0];suite.dirty() end
end
function st.color(id,title,obj,key)
 local c=obj[key];local value=new.float[3](c[1],c[2],c[3]);ui.small(title);imgui.SetNextItemWidth(-1)
 if imgui.ColorEdit3(id,value)then obj[key]={value[0],value[1],value[2]};suite.dirty()end
end
function suite.hudUi()
 local h=st.init()
 suite.toggle('Плавающая статистика поверх игры',h,'enabled')
 if ui.primary(fa.ICON_FA_ARROWS_ALT..'  Настроить на экране',0,30) then st.beginEdit() end
 imgui.SameLine();if ui.m3.button(fa.ICON_FA_UNDO..'  Сбросить блоки',imgui.ImVec2(0,30))then h.blocks=st.defaults();st.selected=nil;suite.dirty()end
 ui.small('Все блоки перемещаются отдельно. Расположение, состав и оформление сохраняются.')
 st.settingsTab=hubTabs('stats_settings_10',{fa.ICON_FA_TH_LARGE..'  Блоки',fa.ICON_FA_PALETTE..'  Оформление',fa.ICON_FA_SLIDERS_H..'  Поведение'},st.settingsTab or 0)
 if st.settingsTab==0 then
  imgui.SetNextItemWidth(-1)
  if imgui.BeginCombo('##hud_add',fa.ICON_FA_PLUS..'  Добавить показатель')then for _,kind in ipairs(st.kinds)do if imgui.Selectable(kind.icon..'  '..kind.title,false)then st.add(kind.id)end end;imgui.EndCombo()end
  for _,b in ipairs(h.blocks)do
   imgui.PushIDStr(b.id)
   local title=(b.title and b.title~='') and b.title or st.kind(b.kind).title
   if imgui.CollapsingHeader(st.kind(b.kind).icon..'  '..title..'##hud_property') then
    suite.toggle('Показывать блок',b,'enabled');suite.toggle('Подпись',b,'showLabel');imgui.SameLine();suite.toggle('Иконка',b,'showIcon')
    suite.input(b.id..'_title','Своя подпись',b,'title',128)
    imgui.SetNextItemWidth(-1)
    if imgui.BeginCombo('##block_metric',st.kind(b.kind).title)then for _,kind in ipairs(st.kinds)do if imgui.Selectable(kind.icon..'  '..kind.title,b.kind==kind.id)then b.kind=kind.id;suite.dirty()end end;imgui.EndCombo()end
    st.slider('##block_width','Ширина',b,'w',100,600,true);st.slider('##block_height','Высота',b,'h',40,220,true);st.slider('##block_font','Размер значения',b,'font',12,32,true)
    local customColor=new.bool(b.customColor==true);if imgui.Checkbox('Свой цвет значения',customColor)then b.customColor=customColor[0];suite.dirty()end
    if b.customColor then b.color=b.color or suite.copy(h.foreground);st.color('##block_color','Цвет значения блока',b,'color')end
    if ui.m3.button(fa.ICON_FA_CROSSHAIRS..'  Выбрать на экране')then st.selected=b.id;st.beginEdit()end
    imgui.SameLine();if ui.m3.button(fa.ICON_FA_TRASH_ALT..'  Удалить блок')then st.remove(b.id);imgui.PopID();break end
   end
   imgui.PopID()
  end
  if #h.blocks==0 then ui.small('Блоков пока нет. Добавь нужные показатели выше.')end
 elseif st.settingsTab==1 then
  suite.toggle('Использовать палитру темы',h,'theme');suite.toggle('Контуры блоков',h,'border');suite.toggle('Показывать подписи',h,'labels')
  st.slider('##hud_scale','Общий масштаб',h,'scale',.65,1.5,false);st.slider('##hud_alpha','Непрозрачность фона',h,'opacity',0,1,false);st.slider('##hud_round','Скругление',h,'radius',0,30,true)
  st.color('##hud_fg','Цвет значений',h,'foreground')
  if h.theme==false then st.color('##hud_bg','Цвет фона',h,'background');st.color('##hud_accent','Цвет подписей и контура',h,'accent')end
 else
  suite.toggle('Показывать вместе с меню NOVA',h,'showInMenu');suite.toggle('Скрывать во время ввода в чат',h,'hideInChat');suite.toggle('Привязывать блоки к сетке при переносе',h,'grid')
  h.gridSize=h.gridSize or 8;st.slider('##hud_grid','Шаг сетки, пиксели',h,'gridSize',2,32,true)
  ui.wrapped('Онлайн считается, пока хелпер работает и персонаж подключён к серверу. За день — отдельно для каждого сервера и персонажа. Перезагрузка Lua сохраняет текущую сессию; новое подключение начинает новую.',ui.muted)
  ui.small('Уровень берётся из SA-MP Score. Ранг используется только выбранный вручную. Статистика не отправляет /stats и не открывает CEF.')
 end
end


end
do
-- Только символы установленного Font Awesome Solid.
ui.m3.iconCatalog={
 {"BOMB","Взрывчатка","Безопасность"},
 {"VIDEO","Видео","Безопасность"},
 {"EXCLAMATION_CIRCLE","Внимание","Безопасность"},
 {"CLOCK","Время","Безопасность"},
 {"BALANCE_SCALE","Закон","Безопасность"},
 {"LOCK","Закрыть","Безопасность"},
 {"DOOR_CLOSED","Закрыть дверь","Безопасность"},
 {"BAN","Запрет","Безопасность"},
 {"SHIELD_ALT","Защита","Безопасность"},
 {"LINK","Наручники / связь","Безопасность"},
 {"SEARCH","Обыск / поиск","Безопасность"},
 {"FIRE_EXTINGUISHER","Огнетушитель","Безопасность"},
 {"UNLOCK","Открыть","Безопасность"},
 {"DOOR_OPEN","Открыть дверь","Безопасность"},
 {"FINGERPRINT","Отпечатки","Безопасность"},
 {"USER_SHIELD","Охрана","Безопасность"},
 {"SEARCH_LOCATION","Поиск места","Безопасность"},
 {"GAVEL","Правосудие","Безопасность"},
 {"EXCLAMATION_TRIANGLE","Предупреждение","Безопасность"},
 {"CROSSHAIRS","Прицел","Безопасность"},
 {"UNLOCK_ALT","Разблокировать","Безопасность"},
 {"USER_SECRET","Расследование","Безопасность"},
 {"UNLINK","Снять наручники","Безопасность"},
 {"BULLSEYE","Цель","Безопасность"},
 {"EXCLAMATION","exclamation","Безопасность"},
 {"EXTERNAL_LINK_ALT","external link alt","Безопасность"},
 {"EXTERNAL_LINK_SQUARE_ALT","external link square alt","Безопасность"},
 {"EYE","eye","Безопасность"},
 {"EYE_DROPPER","eye dropper","Безопасность"},
 {"EYE_SLASH","eye slash","Безопасность"},
 {"LOCK_OPEN","lock open","Безопасность"},
 {"MASK","mask","Безопасность"},
 {"MEH_ROLLING_EYES","meh rolling eyes","Безопасность"},
 {"SEARCH_DOLLAR","search dollar","Безопасность"},
 {"SEARCH_MINUS","search minus","Безопасность"},
 {"SEARCH_PLUS","search plus","Безопасность"},
 {"SKULL","skull","Безопасность"},
 {"SMOKING_BAN","smoking ban","Безопасность"},
 {"THEATER_MASKS","theater masks","Безопасность"},
 {"USER_CLOCK","user clock","Безопасность"},
 {"USER_LOCK","user lock","Безопасность"},
 {"VIDEO_SLASH","video slash","Безопасность"},
 {"MONEY_BILL_WAVE","Деньги","Деньги и работа"},
 {"TOOLS","Инструменты","Деньги и работа"},
 {"HARD_HAT","Каска","Деньги и работа"},
 {"WALLET","Кошелёк","Деньги и работа"},
 {"MONEY_BILL","Купюра","Деньги и работа"},
 {"STORE","Магазин","Деньги и работа"},
 {"HAMMER","Молоток","Деньги и работа"},
 {"COINS","Монеты","Деньги и работа"},
 {"SCREWDRIVER","Отвёртка","Деньги и работа"},
 {"MONEY_CHECK_ALT","Платёж","Деньги и работа"},
 {"PAINT_ROLLER","Покраска","Деньги и работа"},
 {"BRIEFCASE","Работа","Деньги и работа"},
 {"WRENCH","Ремонт","Деньги и работа"},
 {"CASH_REGISTER","cash register","Деньги и работа"},
 {"CHESS_BISHOP","chess bishop","Деньги и работа"},
 {"DOLLAR_SIGN","dollar sign","Деньги и работа"},
 {"EURO_SIGN","euro sign","Деньги и работа"},
 {"FUNNEL_DOLLAR","funnel dollar","Деньги и работа"},
 {"GLOBE_EUROPE","globe europe","Деньги и работа"},
 {"MONEY_BILL_ALT","money bill alt","Деньги и работа"},
 {"MONEY_BILL_WAVE_ALT","money bill wave alt","Деньги и работа"},
 {"MONEY_CHECK","money check","Деньги и работа"},
 {"PAINT_BRUSH","paint brush","Деньги и работа"},
 {"POUND_SIGN","pound sign","Деньги и работа"},
 {"RUBLE_SIGN","ruble sign","Деньги и работа"},
 {"SHOPPING_BAG","shopping bag","Деньги и работа"},
 {"SHOPPING_BASKET","shopping basket","Деньги и работа"},
 {"STORE_ALT","store alt","Деньги и работа"},
 {"TRASH_RESTORE","trash restore","Деньги и работа"},
 {"TRASH_RESTORE_ALT","trash restore alt","Деньги и работа"},
 {"WINDOW_RESTORE","window restore","Деньги и работа"},
 {"YEN_SIGN","yen sign","Деньги и работа"},
 {"ARCHIVE","Архив","Документы"},
 {"FILE_CONTRACT","Договор","Документы"},
 {"FILE_ALT","Документ","Документы"},
 {"BOOKMARK","Закладка","Документы"},
 {"BOOK","Книга","Документы"},
 {"ADDRESS_BOOK","Контакты","Документы"},
 {"COPY","Копия","Документы"},
 {"BOOK_OPEN","Открытая книга","Документы"},
 {"FOLDER","Папка","Документы"},
 {"PASSPORT","Паспорт гражданина","Документы"},
 {"CLIPBOARD","Планшет","Документы"},
 {"FILE_SIGNATURE","Подпись","Документы"},
 {"CLIPBOARD_CHECK","Проверка","Документы"},
 {"ID_BADGE","Пропуск","Документы"},
 {"CLIPBOARD_LIST","Список","Документы"},
 {"BOOK_DEAD","book dead","Документы"},
 {"BOOK_READER","book reader","Документы"},
 {"CERTIFICATE","certificate","Документы"},
 {"COPYRIGHT","copyright","Документы"},
 {"FILE","file","Документы"},
 {"FILE_ARCHIVE","file archive","Документы"},
 {"FILE_AUDIO","file audio","Документы"},
 {"FILE_CODE","file code","Документы"},
 {"FILE_CSV","file csv","Документы"},
 {"FILE_DOWNLOAD","file download","Документы"},
 {"FILE_EXCEL","file excel","Документы"},
 {"FILE_EXPORT","file export","Документы"},
 {"FILE_IMAGE","file image","Документы"},
 {"FILE_IMPORT","file import","Документы"},
 {"FILE_INVOICE","file invoice","Документы"},
 {"FILE_INVOICE_DOLLAR","file invoice dollar","Документы"},
 {"FILE_PDF","file pdf","Документы"},
 {"FILE_POWERPOINT","file powerpoint","Документы"},
 {"FILE_UPLOAD","file upload","Документы"},
 {"FILE_VIDEO","file video","Документы"},
 {"FILE_WORD","file word","Документы"},
 {"FOLDER_MINUS","folder minus","Документы"},
 {"FOLDER_OPEN","folder open","Документы"},
 {"FOLDER_PLUS","folder plus","Документы"},
 {"PASTE","paste","Документы"},
 {"RECEIPT","receipt","Документы"},
 {"SCROLL","scroll","Документы"},
 {"SIGNATURE","signature","Документы"},
 {"STAMP","stamp","Документы"},
 {"SWATCHBOOK","swatchbook","Документы"},
 {"CHECK","Готово","Интерфейс"},
 {"PLUS","Добавить","Интерфейс"},
 {"ELLIPSIS_H","Ещё","Интерфейс"},
 {"TIMES","Закрыть","Интерфейс"},
 {"STAR","Избранное","Интерфейс"},
 {"EDIT","Изменить","Интерфейс"},
 {"IMAGE","Изображение","Интерфейс"},
 {"INFO_CIRCLE","Информация","Интерфейс"},
 {"CALENDAR_ALT","Календарь","Интерфейс"},
 {"PENCIL_ALT","Карандаш","Интерфейс"},
 {"KEYBOARD","Клавиатура","Интерфейс"},
 {"DESKTOP","Компьютер","Интерфейс"},
 {"CIRCLE","Круг","Интерфейс"},
 {"BARS","Меню","Интерфейс"},
 {"COGS","Механизмы","Интерфейс"},
 {"UNDO","Назад / отмена","Интерфейс"},
 {"BELL","Напоминание","Интерфейс"},
 {"COG","Настройки","Интерфейс"},
 {"LAPTOP","Ноутбук","Интерфейс"},
 {"SYNC_ALT","Обновить","Интерфейс"},
 {"HOURGLASS_HALF","Ожидание","Интерфейс"},
 {"SIGNAL","Пинг / сигнал","Интерфейс"},
 {"TH_LARGE","Плитки","Интерфейс"},
 {"REDO","Повторить","Интерфейс"},
 {"CHECK_CIRCLE","Подтвердить","Интерфейс"},
 {"QUESTION_CIRCLE","Помощь","Интерфейс"},
 {"PEN","Ручка","Интерфейс"},
 {"STOPWATCH","Секундомер","Интерфейс"},
 {"SAVE","Сохранить","Интерфейс"},
 {"LIST","Список","Интерфейс"},
 {"CHART_BAR","Статистика","Интерфейс"},
 {"DUMBBELL","Тренировка","Интерфейс"},
 {"MINUS","Убрать","Интерфейс"},
 {"TRASH_ALT","Удалить","Интерфейс"},
 {"CAMERA","Фото","Интерфейс"},
 {"ALIGN_CENTER","align center","Интерфейс"},
 {"ALIGN_JUSTIFY","align justify","Интерфейс"},
 {"ALIGN_LEFT","align left","Интерфейс"},
 {"ALIGN_RIGHT","align right","Интерфейс"},
 {"ANGLE_DOUBLE_DOWN","angle double down","Интерфейс"},
 {"ANGLE_DOUBLE_LEFT","angle double left","Интерфейс"},
 {"ANGLE_DOUBLE_RIGHT","angle double right","Интерфейс"},
 {"ANGLE_DOUBLE_UP","angle double up","Интерфейс"},
 {"ANGLE_DOWN","angle down","Интерфейс"},
 {"ANGLE_LEFT","angle left","Интерфейс"},
 {"ANGLE_RIGHT","angle right","Интерфейс"},
 {"ANGLE_UP","angle up","Интерфейс"},
 {"ARROW_ALT_CIRCLE_DOWN","arrow alt circle down","Интерфейс"},
 {"ARROW_ALT_CIRCLE_LEFT","arrow alt circle left","Интерфейс"},
 {"ARROW_ALT_CIRCLE_RIGHT","arrow alt circle right","Интерфейс"},
 {"ARROW_ALT_CIRCLE_UP","arrow alt circle up","Интерфейс"},
 {"ARROW_CIRCLE_DOWN","arrow circle down","Интерфейс"},
 {"ARROW_CIRCLE_LEFT","arrow circle left","Интерфейс"},
 {"ARROW_CIRCLE_RIGHT","arrow circle right","Интерфейс"},
 {"ARROW_CIRCLE_UP","arrow circle up","Интерфейс"},
 {"ARROW_DOWN","arrow down","Интерфейс"},
 {"ARROW_LEFT","arrow left","Интерфейс"},
 {"ARROW_RIGHT","arrow right","Интерфейс"},
 {"ARROW_UP","arrow up","Интерфейс"},
 {"ARROWS_ALT","arrows alt","Интерфейс"},
 {"ARROWS_ALT_H","arrows alt h","Интерфейс"},
 {"ARROWS_ALT_V","arrows alt v","Интерфейс"},
 {"BELL_SLASH","bell slash","Интерфейс"},
 {"BOX_OPEN","box open","Интерфейс"},
 {"CALENDAR","calendar","Интерфейс"},
 {"CALENDAR_CHECK","calendar check","Интерфейс"},
 {"CALENDAR_DAY","calendar day","Интерфейс"},
 {"CALENDAR_MINUS","calendar minus","Интерфейс"},
 {"CALENDAR_PLUS","calendar plus","Интерфейс"},
 {"CALENDAR_TIMES","calendar times","Интерфейс"},
 {"CALENDAR_WEEK","calendar week","Интерфейс"},
 {"CAMERA_RETRO","camera retro","Интерфейс"},
 {"CHART_AREA","chart area","Интерфейс"},
 {"CHART_LINE","chart line","Интерфейс"},
 {"CHART_PIE","chart pie","Интерфейс"},
 {"CHECK_DOUBLE","check double","Интерфейс"},
 {"CHECK_SQUARE","check square","Интерфейс"},
 {"CHEVRON_CIRCLE_DOWN","chevron circle down","Интерфейс"},
 {"CHEVRON_CIRCLE_LEFT","chevron circle left","Интерфейс"},
 {"CHEVRON_CIRCLE_RIGHT","chevron circle right","Интерфейс"},
 {"CHEVRON_CIRCLE_UP","chevron circle up","Интерфейс"},
 {"CHEVRON_DOWN","chevron down","Интерфейс"},
 {"CHEVRON_LEFT","chevron left","Интерфейс"},
 {"CHEVRON_RIGHT","chevron right","Интерфейс"},
 {"CHEVRON_UP","chevron up","Интерфейс"},
 {"CIRCLE_NOTCH","circle notch","Интерфейс"},
 {"COMPRESS","compress","Интерфейс"},
 {"COMPRESS_ARROWS_ALT","compress arrows alt","Интерфейс"},
 {"CONCIERGE_BELL","concierge bell","Интерфейс"},
 {"DOT_CIRCLE","dot circle","Интерфейс"},
 {"ELLIPSIS_V","ellipsis v","Интерфейс"},
 {"EXPAND","expand","Интерфейс"},
 {"EXPAND_ARROWS_ALT","expand arrows alt","Интерфейс"},
 {"FILTER","filter","Интерфейс"},
 {"FONT","font","Интерфейс"},
 {"FROWN_OPEN","frown open","Интерфейс"},
 {"GRIN_STARS","grin stars","Интерфейс"},
 {"HOURGLASS","hourglass","Интерфейс"},
 {"HOURGLASS_END","hourglass end","Интерфейс"},
 {"HOURGLASS_START","hourglass start","Интерфейс"},
 {"IMAGES","images","Интерфейс"},
 {"INFO","info","Интерфейс"},
 {"LAPTOP_CODE","laptop code","Интерфейс"},
 {"LAYER_GROUP","layer group","Интерфейс"},
 {"LIST_ALT","list alt","Интерфейс"},
 {"LIST_OL","list ol","Интерфейс"},
 {"LIST_UL","list ul","Интерфейс"},
 {"LOCATION_ARROW","location arrow","Интерфейс"},
 {"LONG_ARROW_ALT_DOWN","long arrow alt down","Интерфейс"},
 {"LONG_ARROW_ALT_LEFT","long arrow alt left","Интерфейс"},
 {"LONG_ARROW_ALT_RIGHT","long arrow alt right","Интерфейс"},
 {"LONG_ARROW_ALT_UP","long arrow alt up","Интерфейс"},
 {"MINUS_CIRCLE","minus circle","Интерфейс"},
 {"MINUS_SQUARE","minus square","Интерфейс"},
 {"MOUSE_POINTER","mouse pointer","Интерфейс"},
 {"PAUSE_CIRCLE","pause circle","Интерфейс"},
 {"PEN_ALT","pen alt","Интерфейс"},
 {"PEN_FANCY","pen fancy","Интерфейс"},
 {"PEN_NIB","pen nib","Интерфейс"},
 {"PEN_SQUARE","pen square","Интерфейс"},
 {"PENCIL_RULER","pencil ruler","Интерфейс"},
 {"PLAY_CIRCLE","play circle","Интерфейс"},
 {"PLUS_CIRCLE","plus circle","Интерфейс"},
 {"PLUS_SQUARE","plus square","Интерфейс"},
 {"QUESTION","question","Интерфейс"},
 {"REDO_ALT","redo alt","Интерфейс"},
 {"SLIDERS_H","sliders h","Интерфейс"},
 {"SORT","sort","Интерфейс"},
 {"SORT_ALPHA_DOWN","sort alpha down","Интерфейс"},
 {"SORT_ALPHA_UP","sort alpha up","Интерфейс"},
 {"SORT_AMOUNT_DOWN","sort amount down","Интерфейс"},
 {"SORT_AMOUNT_UP","sort amount up","Интерфейс"},
 {"SORT_DOWN","sort down","Интерфейс"},
 {"SORT_NUMERIC_DOWN","sort numeric down","Интерфейс"},
 {"SORT_NUMERIC_UP","sort numeric up","Интерфейс"},
 {"SORT_UP","sort up","Интерфейс"},
 {"STAR_AND_CRESCENT","star and crescent","Интерфейс"},
 {"STAR_HALF","star half","Интерфейс"},
 {"STAR_HALF_ALT","star half alt","Интерфейс"},
 {"STAR_OF_DAVID","star of david","Интерфейс"},
 {"STAR_OF_LIFE","star of life","Интерфейс"},
 {"STOP_CIRCLE","stop circle","Интерфейс"},
 {"SYNC","sync","Интерфейс"},
 {"TEETH_OPEN","teeth open","Интерфейс"},
 {"TEXT_HEIGHT","text height","Интерфейс"},
 {"TEXT_WIDTH","text width","Интерфейс"},
 {"TH","th","Интерфейс"},
 {"TH_LIST","th list","Интерфейс"},
 {"THERMOMETER","thermometer","Интерфейс"},
 {"THERMOMETER_EMPTY","thermometer empty","Интерфейс"},
 {"THERMOMETER_FULL","thermometer full","Интерфейс"},
 {"THERMOMETER_HALF","thermometer half","Интерфейс"},
 {"THERMOMETER_QUARTER","thermometer quarter","Интерфейс"},
 {"THERMOMETER_THREE_QUARTERS","thermometer three quarters","Интерфейс"},
 {"THUMBS_DOWN","thumbs down","Интерфейс"},
 {"THUMBS_UP","thumbs up","Интерфейс"},
 {"THUMBTACK","thumbtack","Интерфейс"},
 {"TIMES_CIRCLE","times circle","Интерфейс"},
 {"TRASH","trash","Интерфейс"},
 {"UNDO_ALT","undo alt","Интерфейс"},
 {"RUNNING","Бег","Люди"},
 {"USER_MD","Врач","Люди"},
 {"USER_FRIENDS","Друзья","Люди"},
 {"FEMALE","Женщина","Люди"},
 {"HAND_ROCK","Кулак","Люди"},
 {"USERS","Люди","Люди"},
 {"USER_NURSE","Медсестра","Люди"},
 {"MALE","Мужчина","Люди"},
 {"HAND_HOLDING_USD","Передать деньги","Люди"},
 {"USER_CHECK","Подтверждённый игрок","Люди"},
 {"HANDS_HELPING","Помощь","Люди"},
 {"USER_PLUS","Принять","Люди"},
 {"BABY","Ребёнок","Люди"},
 {"HAND_PAPER","Рука","Люди"},
 {"HANDSHAKE","Рукопожатие","Люди"},
 {"WALKING","Сопровождение","Люди"},
 {"USER_MINUS","Уволить","Люди"},
 {"USER_TIMES","Удалить игрока","Люди"},
 {"USER","Человек","Люди"},
 {"CHILD","child","Люди"},
 {"HAND_HOLDING","hand holding","Люди"},
 {"HAND_LIZARD","hand lizard","Люди"},
 {"HAND_MIDDLE_FINGER","hand middle finger","Люди"},
 {"HAND_PEACE","hand peace","Люди"},
 {"HAND_POINT_DOWN","hand point down","Люди"},
 {"HAND_POINT_LEFT","hand point left","Люди"},
 {"HAND_POINT_RIGHT","hand point right","Люди"},
 {"HAND_POINTER","hand pointer","Люди"},
 {"HAND_SCISSORS","hand scissors","Люди"},
 {"HAND_SPOCK","hand spock","Люди"},
 {"HANDS","hands","Люди"},
 {"KHANDA","khanda","Люди"},
 {"PERSON_BOOTH","person booth","Люди"},
 {"PRAYING_HANDS","praying hands","Люди"},
 {"STREET_VIEW","street view","Люди"},
 {"USER_ALT","user alt","Люди"},
 {"USER_ALT_SLASH","user alt slash","Люди"},
 {"USER_ASTRONAUT","user astronaut","Люди"},
 {"USER_CIRCLE","user circle","Люди"},
 {"USER_COG","user cog","Люди"},
 {"USER_EDIT","user edit","Люди"},
 {"USER_GRADUATE","user graduate","Люди"},
 {"USER_INJURED","user injured","Люди"},
 {"USER_NINJA","user ninja","Люди"},
 {"USER_SLASH","user slash","Люди"},
 {"USER_TAG","user tag","Люди"},
 {"USER_TIE","user tie","Люди"},
 {"USERS_COG","users cog","Люди"},
 {"MEDKIT","Аптечка","Медицина"},
 {"HOSPITAL","Больница","Медицина"},
 {"HEART","Здоровье","Медицина"},
 {"TOOTH","Зуб","Медицина"},
 {"CAPSULES","Капсулы","Медицина"},
 {"CRUTCH","Костыль","Медицина"},
 {"WHEELCHAIR","Кресло","Медицина"},
 {"PRESCRIPTION_BOTTLE_ALT","Лекарство","Медицина"},
 {"BRIEFCASE_MEDICAL","Медицинская сумка","Медицина"},
 {"NOTES_MEDICAL","Медкарта","Медицина"},
 {"HOSPITAL_ALT","Медцентр","Медицина"},
 {"STETHOSCOPE","Осмотр","Медицина"},
 {"PROCEDURES","Пациент","Медицина"},
 {"FIRST_AID","Первая помощь","Медицина"},
 {"BAND_AID","Перевязка","Медицина"},
 {"HEARTBEAT","Пульс","Медицина"},
 {"PRESCRIPTION","Рецепт","Медицина"},
 {"AMBULANCE","Скорая помощь","Медицина"},
 {"PILLS","Таблетки","Медицина"},
 {"SYRINGE","Укол","Медицина"},
 {"BONE","bone","Медицина"},
 {"BOOK_MEDICAL","book medical","Медицина"},
 {"BRAIN","brain","Медицина"},
 {"CLINIC_MEDICAL","clinic medical","Медицина"},
 {"COMMENT_MEDICAL","comment medical","Медицина"},
 {"FILE_MEDICAL","file medical","Медицина"},
 {"FILE_MEDICAL_ALT","file medical alt","Медицина"},
 {"FILE_PRESCRIPTION","file prescription","Медицина"},
 {"GRIN_HEARTS","grin hearts","Медицина"},
 {"HAND_HOLDING_HEART","hand holding heart","Медицина"},
 {"HEART_BROKEN","heart broken","Медицина"},
 {"HOSPITAL_SYMBOL","hospital symbol","Медицина"},
 {"KISS_WINK_HEART","kiss wink heart","Медицина"},
 {"LAPTOP_MEDICAL","laptop medical","Медицина"},
 {"PRESCRIPTION_BOTTLE","prescription bottle","Медицина"},
 {"SKULL_CROSSBONES","skull crossbones","Медицина"},
 {"CITY","Город","Места"},
 {"HOME","Дом","Места"},
 {"MAP","Карта","Места"},
 {"BED","Кровать","Места"},
 {"MAP_MARKER_ALT","Метка","Места"},
 {"GLOBE","Мир","Места"},
 {"COMPASS","Навигатор","Места"},
 {"BUILDING","Организация","Места"},
 {"HOTEL","Отель","Места"},
 {"LANDMARK","Правительство","Места"},
 {"WAREHOUSE","Склад","Места"},
 {"TACHOMETER_ALT","Скорость / FPS","Места"},
 {"MAP_PIN","Точка","Места"},
 {"UNIVERSITY","Учреждение","Места"},
 {"FLAG","Флаг","Места"},
 {"CHURCH","Церковь","Места"},
 {"SCHOOL","Школа","Места"},
 {"CAMPGROUND","campground","Места"},
 {"DOLLY_FLATBED","dolly flatbed","Места"},
 {"DRAFTING_COMPASS","drafting compass","Места"},
 {"FLAG_CHECKERED","flag checkered","Места"},
 {"FLAG_USA","flag usa","Места"},
 {"GLOBE_AFRICA","globe africa","Места"},
 {"GLOBE_AMERICAS","globe americas","Места"},
 {"GLOBE_ASIA","globe asia","Места"},
 {"MAP_MARKED","map marked","Места"},
 {"MAP_MARKED_ALT","map marked alt","Места"},
 {"MAP_MARKER","map marker","Места"},
 {"MAP_SIGNS","map signs","Места"},
 {"MONUMENT","monument","Места"},
 {"MOUNTAIN","mountain","Места"},
 {"SITEMAP","sitemap","Места"},
 {"GEM","Алмаз","Разное"},
 {"HAMBURGER","Бургер","Разное"},
 {"BOLT","Быстрое действие","Разное"},
 {"MAGIC","Волшебная палочка","Разное"},
 {"TREE","Дерево","Разное"},
 {"UTENSILS","Еда","Разное"},
 {"UMBRELLA","Зонт","Разное"},
 {"GAMEPAD","Игра","Разное"},
 {"KEY","Ключ","Разное"},
 {"DICE","Кости","Разное"},
 {"COFFEE","Кофе","Разное"},
 {"SMOKING","Курение","Разное"},
 {"CROWN","Лидер","Разное"},
 {"LEAF","Лист","Разное"},
 {"MOON","Луна","Разное"},
 {"MEDAL","Медаль","Разное"},
 {"FOOTBALL_BALL","Мяч","Разное"},
 {"TROPHY","Награда","Разное"},
 {"GLASS_MARTINI_ALT","Напиток","Разное"},
 {"CLOUD","Облако","Разное"},
 {"FIRE","Огонь","Разное"},
 {"BEER","Пиво","Разное"},
 {"PIZZA_SLICE","Пицца","Разное"},
 {"GIFT","Подарок","Разное"},
 {"CANNABIS","Растение","Разное"},
 {"SEEDLING","Росток","Разное"},
 {"FISH","Рыба","Разное"},
 {"SNOWFLAKE","Снег","Разное"},
 {"SUN","Солнце","Разное"},
 {"BREAD_SLICE","Хлеб","Разное"},
 {"PALETTE","Цвет","Разное"},
 {"APPLE_ALT","Яблоко","Разное"},
 {"AD","ad","Разное"},
 {"ADJUST","adjust","Разное"},
 {"AIR_FRESHENER","air freshener","Разное"},
 {"ALLERGIES","allergies","Разное"},
 {"AMERICAN_SIGN_LANGUAGE_INTERPRETING","american sign language interpreting","Разное"},
 {"ANGRY","angry","Разное"},
 {"ANKH","ankh","Разное"},
 {"ARCHWAY","archway","Разное"},
 {"ASSISTIVE_LISTENING_SYSTEMS","assistive listening systems","Разное"},
 {"ASTERISK","asterisk","Разное"},
 {"AT","at","Разное"},
 {"ATLAS","atlas","Разное"},
 {"ATOM","atom","Разное"},
 {"AUDIO_DESCRIPTION","audio description","Разное"},
 {"AWARD","award","Разное"},
 {"BACKSPACE","backspace","Разное"},
 {"BACKWARD","backward","Разное"},
 {"BACON","bacon","Разное"},
 {"BARCODE","barcode","Разное"},
 {"BASEBALL_BALL","baseball ball","Разное"},
 {"BASKETBALL_BALL","basketball ball","Разное"},
 {"BATH","bath","Разное"},
 {"BATTERY_EMPTY","battery empty","Разное"},
 {"BATTERY_FULL","battery full","Разное"},
 {"BATTERY_HALF","battery half","Разное"},
 {"BATTERY_QUARTER","battery quarter","Разное"},
 {"BATTERY_THREE_QUARTERS","battery three quarters","Разное"},
 {"BEZIER_CURVE","bezier curve","Разное"},
 {"BIBLE","bible","Разное"},
 {"BINOCULARS","binoculars","Разное"},
 {"BIOHAZARD","biohazard","Разное"},
 {"BIRTHDAY_CAKE","birthday cake","Разное"},
 {"BLENDER","blender","Разное"},
 {"BLIND","blind","Разное"},
 {"BLOG","blog","Разное"},
 {"BOLD","bold","Разное"},
 {"BONG","bong","Разное"},
 {"BOWLING_BALL","bowling ball","Разное"},
 {"BOX","box","Разное"},
 {"BOXES","boxes","Разное"},
 {"BRAILLE","braille","Разное"},
 {"BROOM","broom","Разное"},
 {"BRUSH","brush","Разное"},
 {"BUG","bug","Разное"},
 {"BURN","burn","Разное"},
 {"CALCULATOR","calculator","Разное"},
 {"CANDY_CANE","candy cane","Разное"},
 {"CAT","cat","Разное"},
 {"CHAIR","chair","Разное"},
 {"CHALKBOARD","chalkboard","Разное"},
 {"CHALKBOARD_TEACHER","chalkboard teacher","Разное"},
 {"CHARGING_STATION","charging station","Разное"},
 {"CHEESE","cheese","Разное"},
 {"CHESS","chess","Разное"},
 {"CHESS_BOARD","chess board","Разное"},
 {"CHESS_KING","chess king","Разное"},
 {"CHESS_KNIGHT","chess knight","Разное"},
 {"CHESS_PAWN","chess pawn","Разное"},
 {"CHESS_QUEEN","chess queen","Разное"},
 {"CHESS_ROOK","chess rook","Разное"},
 {"CLONE","clone","Разное"},
 {"CLOSED_CAPTIONING","closed captioning","Разное"},
 {"CLOUD_DOWNLOAD_ALT","cloud download alt","Разное"},
 {"CLOUD_MEATBALL","cloud meatball","Разное"},
 {"CLOUD_MOON","cloud moon","Разное"},
 {"CLOUD_MOON_RAIN","cloud moon rain","Разное"},
 {"CLOUD_RAIN","cloud rain","Разное"},
 {"CLOUD_SHOWERS_HEAVY","cloud showers heavy","Разное"},
 {"CLOUD_SUN","cloud sun","Разное"},
 {"CLOUD_SUN_RAIN","cloud sun rain","Разное"},
 {"CLOUD_UPLOAD_ALT","cloud upload alt","Разное"},
 {"COCKTAIL","cocktail","Разное"},
 {"CODE","code","Разное"},
 {"CODE_BRANCH","code branch","Разное"},
 {"COLUMNS","columns","Разное"},
 {"COMPACT_DISC","compact disc","Разное"},
 {"COOKIE","cookie","Разное"},
 {"COOKIE_BITE","cookie bite","Разное"},
 {"COUCH","couch","Разное"},
 {"CROP","crop","Разное"},
 {"CROP_ALT","crop alt","Разное"},
 {"CROSS","cross","Разное"},
 {"CROW","crow","Разное"},
 {"CUBE","cube","Разное"},
 {"CUBES","cubes","Разное"},
 {"CUT","cut","Разное"},
 {"DATABASE","database","Разное"},
 {"DEAF","deaf","Разное"},
 {"DEMOCRAT","democrat","Разное"},
 {"DHARMACHAKRA","dharmachakra","Разное"},
 {"DIAGNOSES","diagnoses","Разное"},
 {"DICE_D20","dice d20","Разное"},
 {"DICE_D6","dice d6","Разное"},
 {"DICE_FIVE","dice five","Разное"},
 {"DICE_FOUR","dice four","Разное"},
 {"DICE_ONE","dice one","Разное"},
 {"DICE_SIX","dice six","Разное"},
 {"DICE_THREE","dice three","Разное"},
 {"DICE_TWO","dice two","Разное"},
 {"DIGITAL_TACHOGRAPH","digital tachograph","Разное"},
 {"DIRECTIONS","directions","Разное"},
 {"DIVIDE","divide","Разное"},
 {"DIZZY","dizzy","Разное"},
 {"DNA","dna","Разное"},
 {"DOG","dog","Разное"},
 {"DOLLY","dolly","Разное"},
 {"DONATE","donate","Разное"},
 {"DOVE","dove","Разное"},
 {"DOWNLOAD","download","Разное"},
 {"DRAGON","dragon","Разное"},
 {"DRAW_POLYGON","draw polygon","Разное"},
 {"DRUM","drum","Разное"},
 {"DRUM_STEELPAN","drum steelpan","Разное"},
 {"DRUMSTICK_BITE","drumstick bite","Разное"},
 {"DUMPSTER","dumpster","Разное"},
 {"DUMPSTER_FIRE","dumpster fire","Разное"},
 {"DUNGEON","dungeon","Разное"},
 {"EGG","egg","Разное"},
 {"EJECT","eject","Разное"},
 {"EQUALS","equals","Разное"},
 {"ERASER","eraser","Разное"},
 {"ETHERNET","ethernet","Разное"},
 {"EXCHANGE_ALT","exchange alt","Разное"},
 {"FAST_BACKWARD","fast backward","Разное"},
 {"FAST_FORWARD","fast forward","Разное"},
 {"FEATHER","feather","Разное"},
 {"FEATHER_ALT","feather alt","Разное"},
 {"FIGHTER_JET","fighter jet","Разное"},
 {"FILL","fill","Разное"},
 {"FILL_DRIP","fill drip","Разное"},
 {"FILM","film","Разное"},
 {"FIRE_ALT","fire alt","Разное"},
 {"FIST_RAISED","fist raised","Разное"},
 {"FLASK","flask","Разное"},
 {"FLUSHED","flushed","Разное"},
 {"FORWARD","forward","Разное"},
 {"FROG","frog","Разное"},
 {"FROWN","frown","Разное"},
 {"FUTBOL","futbol","Разное"},
 {"GENDERLESS","genderless","Разное"},
 {"GHOST","ghost","Разное"},
 {"GIFTS","gifts","Разное"},
 {"GLASS_CHEERS","glass cheers","Разное"},
 {"GLASS_MARTINI","glass martini","Разное"},
 {"GLASS_WHISKEY","glass whiskey","Разное"},
 {"GLASSES","glasses","Разное"},
 {"GOLF_BALL","golf ball","Разное"},
 {"GOPURAM","gopuram","Разное"},
 {"GRADUATION_CAP","graduation cap","Разное"},
 {"GREATER_THAN","greater than","Разное"},
 {"GREATER_THAN_EQUAL","greater than equal","Разное"},
 {"GRIMACE","grimace","Разное"},
 {"GRIN","grin","Разное"},
 {"GRIN_ALT","grin alt","Разное"},
 {"GRIN_BEAM","grin beam","Разное"},
 {"GRIN_BEAM_SWEAT","grin beam sweat","Разное"},
 {"GRIN_SQUINT","grin squint","Разное"},
 {"GRIN_SQUINT_TEARS","grin squint tears","Разное"},
 {"GRIN_TEARS","grin tears","Разное"},
 {"GRIN_TONGUE","grin tongue","Разное"},
 {"GRIN_TONGUE_SQUINT","grin tongue squint","Разное"},
 {"GRIN_TONGUE_WINK","grin tongue wink","Разное"},
 {"GRIN_WINK","grin wink","Разное"},
 {"GRIP_HORIZONTAL","grip horizontal","Разное"},
 {"GRIP_LINES","grip lines","Разное"},
 {"GRIP_LINES_VERTICAL","grip lines vertical","Разное"},
 {"GRIP_VERTICAL","grip vertical","Разное"},
 {"GUITAR","guitar","Разное"},
 {"H_SQUARE","h square","Разное"},
 {"HAMSA","hamsa","Разное"},
 {"HANUKIAH","hanukiah","Разное"},
 {"HASHTAG","hashtag","Разное"},
 {"HAT_WIZARD","hat wizard","Разное"},
 {"HAYKAL","haykal","Разное"},
 {"HDD","hdd","Разное"},
 {"HEADING","heading","Разное"},
 {"HIGHLIGHTER","highlighter","Разное"},
 {"HIKING","hiking","Разное"},
 {"HIPPO","hippo","Разное"},
 {"HISTORY","history","Разное"},
 {"HOCKEY_PUCK","hockey puck","Разное"},
 {"HOLLY_BERRY","holly berry","Разное"},
 {"HORSE","horse","Разное"},
 {"HORSE_HEAD","horse head","Разное"},
 {"HOT_TUB","hot tub","Разное"},
 {"HOTDOG","hotdog","Разное"},
 {"HOUSE_DAMAGE","house damage","Разное"},
 {"HRYVNIA","hryvnia","Разное"},
 {"I_CURSOR","i cursor","Разное"},
 {"ICE_CREAM","ice cream","Разное"},
 {"ICICLES","icicles","Разное"},
 {"IGLOO","igloo","Разное"},
 {"INBOX","inbox","Разное"},
 {"INDENT","indent","Разное"},
 {"INDUSTRY","industry","Разное"},
 {"INFINITY","infinity","Разное"},
 {"ITALIC","italic","Разное"},
 {"JEDI","jedi","Разное"},
 {"JOINT","joint","Разное"},
 {"JOURNAL_WHILLS","journal whills","Разное"},
 {"KAABA","kaaba","Разное"},
 {"KISS","kiss","Разное"},
 {"KISS_BEAM","kiss beam","Разное"},
 {"KIWI_BIRD","kiwi bird","Разное"},
 {"LANGUAGE","language","Разное"},
 {"LAUGH","laugh","Разное"},
 {"LAUGH_BEAM","laugh beam","Разное"},
 {"LAUGH_SQUINT","laugh squint","Разное"},
 {"LAUGH_WINK","laugh wink","Разное"},
 {"LEMON","lemon","Разное"},
 {"LESS_THAN","less than","Разное"},
 {"LESS_THAN_EQUAL","less than equal","Разное"},
 {"LEVEL_DOWN_ALT","level down alt","Разное"},
 {"LEVEL_UP_ALT","level up alt","Разное"},
 {"LIFE_RING","life ring","Разное"},
 {"LIGHTBULB","lightbulb","Разное"},
 {"LIRA_SIGN","lira sign","Разное"},
 {"LOW_VISION","low vision","Разное"},
 {"MAGNET","magnet","Разное"},
 {"MARKER","marker","Разное"},
 {"MARS","mars","Разное"},
 {"MARS_DOUBLE","mars double","Разное"},
 {"MARS_STROKE","mars stroke","Разное"},
 {"MARS_STROKE_H","mars stroke h","Разное"},
 {"MARS_STROKE_V","mars stroke v","Разное"},
 {"MEH","meh","Разное"},
 {"MEH_BLANK","meh blank","Разное"},
 {"MEMORY","memory","Разное"},
 {"MENORAH","menorah","Разное"},
 {"MERCURY","mercury","Разное"},
 {"METEOR","meteor","Разное"},
 {"MICROCHIP","microchip","Разное"},
 {"MICROSCOPE","microscope","Разное"},
 {"MITTEN","mitten","Разное"},
 {"MORTAR_PESTLE","mortar pestle","Разное"},
 {"MOSQUE","mosque","Разное"},
 {"MUG_HOT","mug hot","Разное"},
 {"MUSIC","music","Разное"},
 {"NETWORK_WIRED","network wired","Разное"},
 {"NEUTER","neuter","Разное"},
 {"NOT_EQUAL","not equal","Разное"},
 {"OBJECT_GROUP","object group","Разное"},
 {"OBJECT_UNGROUP","object ungroup","Разное"},
 {"OM","om","Разное"},
 {"OTTER","otter","Разное"},
 {"OUTDENT","outdent","Разное"},
 {"PAGER","pager","Разное"},
 {"PALLET","pallet","Разное"},
 {"PAPERCLIP","paperclip","Разное"},
 {"PARACHUTE_BOX","parachute box","Разное"},
 {"PARAGRAPH","paragraph","Разное"},
 {"PASTAFARIANISM","pastafarianism","Разное"},
 {"PAUSE","pause","Разное"},
 {"PAW","paw","Разное"},
 {"PEACE","peace","Разное"},
 {"PEPPER_HOT","pepper hot","Разное"},
 {"PERCENT","percent","Разное"},
 {"PERCENTAGE","percentage","Разное"},
 {"PIGGY_BANK","piggy bank","Разное"},
 {"PLAY","play","Разное"},
 {"PLUG","plug","Разное"},
 {"PODCAST","podcast","Разное"},
 {"POLL","poll","Разное"},
 {"POLL_H","poll h","Разное"},
 {"POO","poo","Разное"},
 {"POO_STORM","poo storm","Разное"},
 {"POOP","poop","Разное"},
 {"PORTRAIT","portrait","Разное"},
 {"POWER_OFF","power off","Разное"},
 {"PRAY","pray","Разное"},
 {"PRINT","print","Разное"},
 {"PROJECT_DIAGRAM","project diagram","Разное"},
 {"PUZZLE_PIECE","puzzle piece","Разное"},
 {"QRCODE","qrcode","Разное"},
 {"QUIDDITCH","quidditch","Разное"},
 {"QUOTE_LEFT","quote left","Разное"},
 {"QUOTE_RIGHT","quote right","Разное"},
 {"QURAN","quran","Разное"},
 {"RADIATION","radiation","Разное"},
 {"RADIATION_ALT","radiation alt","Разное"},
 {"RAINBOW","rainbow","Разное"},
 {"RANDOM","random","Разное"},
 {"RECYCLE","recycle","Разное"},
 {"REGISTERED","registered","Разное"},
 {"REPLY","reply","Разное"},
 {"REPLY_ALL","reply all","Разное"},
 {"REPUBLICAN","republican","Разное"},
 {"RESTROOM","restroom","Разное"},
 {"RETWEET","retweet","Разное"},
 {"RIBBON","ribbon","Разное"},
 {"RING","ring","Разное"},
 {"ROBOT","robot","Разное"},
 {"ROUTE","route","Разное"},
 {"RULER","ruler","Разное"},
 {"RULER_COMBINED","ruler combined","Разное"},
 {"RULER_HORIZONTAL","ruler horizontal","Разное"},
 {"RULER_VERTICAL","ruler vertical","Разное"},
 {"RUPEE_SIGN","rupee sign","Разное"},
 {"SAD_CRY","sad cry","Разное"},
 {"SAD_TEAR","sad tear","Разное"},
 {"SERVER","server","Разное"},
 {"SHAPES","shapes","Разное"},
 {"SHARE","share","Разное"},
 {"SHARE_ALT","share alt","Разное"},
 {"SHARE_ALT_SQUARE","share alt square","Разное"},
 {"SHARE_SQUARE","share square","Разное"},
 {"SHEKEL_SIGN","shekel sign","Разное"},
 {"SHOE_PRINTS","shoe prints","Разное"},
 {"SHOWER","shower","Разное"},
 {"SIGN","sign","Разное"},
 {"SIGN_IN_ALT","sign in alt","Разное"},
 {"SIGN_LANGUAGE","sign language","Разное"},
 {"SIGN_OUT_ALT","sign out alt","Разное"},
 {"SKATING","skating","Разное"},
 {"SKIING","skiing","Разное"},
 {"SKIING_NORDIC","skiing nordic","Разное"},
 {"SLASH","slash","Разное"},
 {"SLEIGH","sleigh","Разное"},
 {"SMILE","smile","Разное"},
 {"SMILE_BEAM","smile beam","Разное"},
 {"SMILE_WINK","smile wink","Разное"},
 {"SMOG","smog","Разное"},
 {"SNOWBOARDING","snowboarding","Разное"},
 {"SNOWMAN","snowman","Разное"},
 {"SNOWPLOW","snowplow","Разное"},
 {"SOCKS","socks","Разное"},
 {"SOLAR_PANEL","solar panel","Разное"},
 {"SPA","spa","Разное"},
 {"SPIDER","spider","Разное"},
 {"SPINNER","spinner","Разное"},
 {"SPLOTCH","splotch","Разное"},
 {"SPRAY_CAN","spray can","Разное"},
 {"SQUARE","square","Разное"},
 {"SQUARE_FULL","square full","Разное"},
 {"SQUARE_ROOT_ALT","square root alt","Разное"},
 {"STEP_BACKWARD","step backward","Разное"},
 {"STEP_FORWARD","step forward","Разное"},
 {"STICKY_NOTE","sticky note","Разное"},
 {"STOP","stop","Разное"},
 {"STREAM","stream","Разное"},
 {"STRIKETHROUGH","strikethrough","Разное"},
 {"STROOPWAFEL","stroopwafel","Разное"},
 {"SUBSCRIPT","subscript","Разное"},
 {"SUITCASE","suitcase","Разное"},
 {"SUITCASE_ROLLING","suitcase rolling","Разное"},
 {"SUPERSCRIPT","superscript","Разное"},
 {"SURPRISE","surprise","Разное"},
 {"SWIMMER","swimmer","Разное"},
 {"SWIMMING_POOL","swimming pool","Разное"},
 {"SYNAGOGUE","synagogue","Разное"},
 {"TABLE","table","Разное"},
 {"TABLE_TENNIS","table tennis","Разное"},
 {"TABLET","tablet","Разное"},
 {"TABLET_ALT","tablet alt","Разное"},
 {"TABLETS","tablets","Разное"},
 {"TAG","tag","Разное"},
 {"TAGS","tags","Разное"},
 {"TAPE","tape","Разное"},
 {"TASKS","tasks","Разное"},
 {"TEETH","teeth","Разное"},
 {"TEMPERATURE_HIGH","temperature high","Разное"},
 {"TEMPERATURE_LOW","temperature low","Разное"},
 {"TENGE","tenge","Разное"},
 {"TERMINAL","terminal","Разное"},
 {"TICKET_ALT","ticket alt","Разное"},
 {"TINT","tint","Разное"},
 {"TINT_SLASH","tint slash","Разное"},
 {"TIRED","tired","Разное"},
 {"TOGGLE_OFF","toggle off","Разное"},
 {"TOGGLE_ON","toggle on","Разное"},
 {"TOILET","toilet","Разное"},
 {"TOILET_PAPER","toilet paper","Разное"},
 {"TOOLBOX","toolbox","Разное"},
 {"TORAH","torah","Разное"},
 {"TORII_GATE","torii gate","Разное"},
 {"TRACTOR","tractor","Разное"},
 {"TRADEMARK","trademark","Разное"},
 {"TRANSGENDER","transgender","Разное"},
 {"TRANSGENDER_ALT","transgender alt","Разное"},
 {"TSHIRT","tshirt","Разное"},
 {"TTY","tty","Разное"},
 {"TV","tv","Разное"},
 {"UMBRELLA_BEACH","umbrella beach","Разное"},
 {"UNDERLINE","underline","Разное"},
 {"UNIVERSAL_ACCESS","universal access","Разное"},
 {"UPLOAD","upload","Разное"},
 {"UTENSIL_SPOON","utensil spoon","Разное"},
 {"VECTOR_SQUARE","vector square","Разное"},
 {"VENUS","venus","Разное"},
 {"VENUS_DOUBLE","venus double","Разное"},
 {"VENUS_MARS","venus mars","Разное"},
 {"VIAL","vial","Разное"},
 {"VIALS","vials","Разное"},
 {"VIHARA","vihara","Разное"},
 {"VOLLEYBALL_BALL","volleyball ball","Разное"},
 {"VOLUME_DOWN","volume down","Разное"},
 {"VOLUME_MUTE","volume mute","Разное"},
 {"VOLUME_OFF","volume off","Разное"},
 {"VOLUME_UP","volume up","Разное"},
 {"VOTE_YEA","vote yea","Разное"},
 {"WATER","water","Разное"},
 {"WAVE_SQUARE","wave square","Разное"},
 {"WEIGHT","weight","Разное"},
 {"WEIGHT_HANGING","weight hanging","Разное"},
 {"WIND","wind","Разное"},
 {"WINDOW_CLOSE","window close","Разное"},
 {"WINDOW_MAXIMIZE","window maximize","Разное"},
 {"WINDOW_MINIMIZE","window minimize","Разное"},
 {"WINE_BOTTLE","wine bottle","Разное"},
 {"WINE_GLASS","wine glass","Разное"},
 {"WINE_GLASS_ALT","wine glass alt","Разное"},
 {"WON_SIGN","won sign","Разное"},
 {"X_RAY","x ray","Разное"},
 {"YIN_YANG","yin yang","Разное"},
 {"SATELLITE_DISH","Антенна","Связь"},
 {"NEWSPAPER","Газета","Связь"},
 {"HEADSET","Гарнитура","Связь"},
 {"PHONE_VOLUME","Громкая связь","Связь"},
 {"COMMENT_DOTS","Диалог","Связь"},
 {"MICROPHONE","Микрофон","Связь"},
 {"MOBILE_ALT","Мобильный телефон","Связь"},
 {"BULLHORN","Объявление","Связь"},
 {"ENVELOPE","Письмо","Связь"},
 {"WIFI","Связь","Связь"},
 {"SMS","СМС","Связь"},
 {"COMMENT","Сообщение","Связь"},
 {"PHONE","Телефон","Связь"},
 {"COMMENTS","Чат","Связь"},
 {"MICROPHONE_ALT","Эфир","Связь"},
 {"BLENDER_PHONE","blender phone","Связь"},
 {"COMMENT_ALT","comment alt","Связь"},
 {"COMMENT_DOLLAR","comment dollar","Связь"},
 {"COMMENT_SLASH","comment slash","Связь"},
 {"COMMENTS_DOLLAR","comments dollar","Связь"},
 {"ENVELOPE_OPEN","envelope open","Связь"},
 {"ENVELOPE_OPEN_TEXT","envelope open text","Связь"},
 {"ENVELOPE_SQUARE","envelope square","Связь"},
 {"FAX","fax","Связь"},
 {"HEADPHONES","headphones","Связь"},
 {"HEADPHONES_ALT","headphones alt","Связь"},
 {"MAIL_BULK","mail bulk","Связь"},
 {"MICROPHONE_ALT_SLASH","microphone alt slash","Связь"},
 {"MICROPHONE_SLASH","microphone slash","Связь"},
 {"MOBILE","mobile","Связь"},
 {"PHONE_SLASH","phone slash","Связь"},
 {"PHONE_SQUARE","phone square","Связь"},
 {"RSS","rss","Связь"},
 {"RSS_SQUARE","rss square","Связь"},
 {"SATELLITE","satellite","Связь"},
 {"CAR_CRASH","Авария","Транспорт"},
 {"BUS","Автобус","Транспорт"},
 {"CAR","Автомобиль","Транспорт"},
 {"CAR_BATTERY","Аккумулятор","Транспорт"},
 {"BICYCLE","Велосипед","Транспорт"},
 {"HELICOPTER","Вертолёт","Транспорт"},
 {"TRUCK","Грузовик","Транспорт"},
 {"TRUCK_MOVING","Грузовой фургон","Транспорт"},
 {"ROAD","Дорога","Транспорт"},
 {"GAS_PUMP","Заправка","Транспорт"},
 {"SHIP","Корабль","Транспорт"},
 {"CAR_ALT","Легковой автомобиль","Транспорт"},
 {"CAR_SIDE","Машина сбоку","Транспорт"},
 {"OIL_CAN","Моторное масло","Транспорт"},
 {"MOTORCYCLE","Мотоцикл","Транспорт"},
 {"PAPER_PLANE","Отправить","Транспорт"},
 {"PARKING","Парковка","Транспорт"},
 {"ID_CARD","Паспорт","Транспорт"},
 {"TRUCK_PICKUP","Пикап","Транспорт"},
 {"BROADCAST_TOWER","Радиосвязь","Транспорт"},
 {"PLANE","Самолёт","Транспорт"},
 {"TRAFFIC_LIGHT","Светофор","Транспорт"},
 {"TAXI","Такси","Транспорт"},
 {"ID_CARD_ALT","Удостоверение","Транспорт"},
 {"ANCHOR","Якорь","Транспорт"},
 {"ADDRESS_CARD","address card","Транспорт"},
 {"BABY_CARRIAGE","baby carriage","Транспорт"},
 {"BUS_ALT","bus alt","Транспорт"},
 {"BUSINESS_TIME","business time","Транспорт"},
 {"CARET_DOWN","caret down","Транспорт"},
 {"CARET_LEFT","caret left","Транспорт"},
 {"CARET_RIGHT","caret right","Транспорт"},
 {"CARET_SQUARE_DOWN","caret square down","Транспорт"},
 {"CARET_SQUARE_LEFT","caret square left","Транспорт"},
 {"CARET_SQUARE_RIGHT","caret square right","Транспорт"},
 {"CARET_SQUARE_UP","caret square up","Транспорт"},
 {"CARET_UP","caret up","Транспорт"},
 {"CARROT","carrot","Транспорт"},
 {"CART_ARROW_DOWN","cart arrow down","Транспорт"},
 {"CART_PLUS","cart plus","Транспорт"},
 {"CREDIT_CARD","credit card","Транспорт"},
 {"LUGGAGE_CART","luggage cart","Транспорт"},
 {"PEOPLE_CARRY","people carry","Транспорт"},
 {"PLACE_OF_WORSHIP","place of worship","Транспорт"},
 {"PLANE_ARRIVAL","plane arrival","Транспорт"},
 {"PLANE_DEPARTURE","plane departure","Транспорт"},
 {"ROCKET","rocket","Транспорт"},
 {"SD_CARD","sd card","Транспорт"},
 {"SHIPPING_FAST","shipping fast","Транспорт"},
 {"SHOPPING_CART","shopping cart","Транспорт"},
 {"SHUTTLE_VAN","shuttle van","Транспорт"},
 {"SIM_CARD","sim card","Транспорт"},
 {"SPACE_SHUTTLE","space shuttle","Транспорт"},
 {"SUBWAY","subway","Транспорт"},
 {"TRAIN","train","Транспорт"},
 {"TRAM","tram","Транспорт"},
 {"TRUCK_LOADING","truck loading","Транспорт"},
 {"TRUCK_MONSTER","truck monster","Транспорт"},
 {"VR_CARDBOARD","vr cardboard","Транспорт"},
}
ui.m3.iconCategories={"Все","Медицина","Транспорт","Документы","Безопасность","Люди","Связь","Деньги и работа","Места","Интерфейс","Разное"}

-- Единые карточки и навигация назад.
function ui.m3.gridLayout(width,count,minWidth)
 local gap=10;local columns=width>=((minWidth or 250)*2+gap) and 2 or 1
 local cell=math.floor((width-gap*(columns-1))/columns)
 return {columns=columns,width=cell,height=106,gap=gap,rows=math.ceil(count/columns)}
end
function ui.m3.cardGrid(id,entries,click)
 local origin=imgui.GetCursorPos();local grid=ui.m3.gridLayout(imgui.GetContentRegionAvail().x,#entries)
 for i,e in ipairs(entries) do
  local col=(i-1)%grid.columns;local row=math.floor((i-1)/grid.columns)
  imgui.SetCursorPos(imgui.ImVec2(origin.x+col*(grid.width+grid.gap),origin.y+row*(grid.height+grid.gap)))
  local pos=imgui.GetCursorScreenPos();local pressed=imgui.InvisibleButton('##grid_'..id..i,imgui.ImVec2(grid.width,grid.height));local hover=imgui.IsItemHovered();local draw=imgui.GetWindowDrawList()
  draw:AddRectFilled(pos,imgui.ImVec2(pos.x+grid.width,pos.y+grid.height),ui.m3.color(hover and ui.m3.tonal(true) or ui.m3.container),16)
  draw:AddCircleFilled(imgui.ImVec2(pos.x+25,pos.y+26),14,ui.m3.color(ui.m3.tonal(true)),40)
  local font=uiFonts.body or imgui.GetFont();local size=font.FontSize or 13
  imgui.PushFont(font);local iconWidth=imgui.CalcTextSize(e[3]).x;imgui.PopFont()
  ui.m3.centerGlyph(draw,pos.x+25,pos.y+26,e[3],font,size,ui.accent())
  draw:PushClipRect(imgui.ImVec2(pos.x+14,pos.y+10),imgui.ImVec2(pos.x+grid.width-14,pos.y+grid.height-10),true)
  ui.m3.textAt(draw,pos.x+48,pos.y+26-(uiFonts.heading.FontSize or 15)/2,ui.m3.fit(e[1],grid.width-62,uiFonts.heading),ui.text,uiFonts.heading,uiFonts.heading.FontSize)
  ui.m3.textAt(draw,pos.x+16,pos.y+52,e[2],ui.muted,uiFonts.small,uiFonts.small.FontSize,grid.width-32)
  draw:PopClipRect()
  if pressed then click(e[4]);break end
 end
 imgui.SetCursorPos(imgui.ImVec2(origin.x,origin.y+grid.rows*(grid.height+grid.gap)));imgui.Dummy(imgui.ImVec2(0,1))
end
function ui.m3.backKind()
 if activeTab[0]==14 then return 'rules'end
 if activeTab[0]==8 and ui.m3.iconPicker then return 'icons' end
 if activeTab[0]==8 and (suite.wheelChoice or 0)==1 then return 'wheel' end
 if activeTab[0]==11 and workspaceChoice>=0 then return 'organizer' end
 if activeTab[0]==13 and (suite.settingsChoice or -1)>=0 then return 'personal' end
end
function ui.m3.back()
 local kind=ui.m3.backKind()
 if kind=='rules'then ui.m3.go(0);ui.m3.homeChoice=0
 elseif kind=='icons' then ui.m3.iconPicker=nil
 elseif kind=='wheel' then suite.wheelChoice=0
 elseif kind=='organizer' then workspaceChoice=-1
 elseif kind=='personal' then suite.settingsChoice=-1
 else open[0]=false end
end
function ui.m3.backButton(label)
 if ui.m3.button(fa.ICON_FA_ARROW_LEFT..'  '..label..'##nova_back',imgui.ImVec2(0,30))then ui.m3.back();return true end
 imgui.Spacing();return false
end
function ui.workspace()
 if workspaceChoice==0 then ui.m3.go(14);return end -- Старые внутренние ссылки.
 if workspaceChoice<0 then
  ui.m3.cardGrid('organizer',{{'Избранное','Сохранённые документы и главы',fa.ICON_FA_STAR,1},{'Заметки и задачи','Личные записи и план на день',fa.ICON_FA_EDIT,2},{'Напоминания','Таймеры для твоих дел',fa.ICON_FA_BELL,3},{'Журнал смены','События, время работы и отчёт',fa.ICON_FA_CLIPBOARD_LIST,4}},function(id)workspaceChoice=id end)
  return
 end
 if ui.m3.backButton('К органайзеру')then return end
 if workspaceChoice==1 then suite.bookmarksUi()elseif workspaceChoice==2 then ui.notebook()elseif workspaceChoice==3 then ui.reminders()else suite.journalUi()end
end
function ui.rulesPage()
 if ui.m3.backButton('На главную')then return end
 ui.rules()
end
suite.settingsChoice=-1
function suite.settingsUi()
 if (suite.settingsChoice or -1)<0 then
  ui.m3.cardGrid('personal',{{'Профили','Сохранённые наборы биндов, РП и оформления',fa.ICON_FA_LAYER_GROUP,0},{'Чат','Подсветка важных сообщений и уведомления',fa.ICON_FA_COMMENT,1},{'Плавающая статистика','Показатели, блоки и расположение на экране',fa.ICON_FA_CHART_BAR,2},{'Часы CTime','Шрифт, время, цвет и положение',fa.ICON_FA_CLOCK,3},{'Оформление и управление','Тема, анимации, открытие и боковое меню',fa.ICON_FA_PALETTE,4},{'Игра','Включение AntiAFK и подсказка перезапуска',fa.ICON_FA_GAMEPAD,5},{'Обновления','Автообновление, проверка версии и установка',fa.ICON_FA_CLOUD_DOWNLOAD_ALT,6}},function(id)suite.settingsChoice=id end)
  return
 end
 if ui.m3.backButton('К персонализации')then return end
 -- Явное соответствие карточки и страницы; неизвестный индекс возвращает
 -- к карточкам и никогда не открывает AntiAFK как запасной раздел.
 local pages={[0]=suite.profilesUi,[1]=suite.chatUi,[2]=suite.hudUi,[3]=suite.m3Clock,[4]=ui.appearance,[5]=suite.gameSettingsUi,[6]=suite.updater.ui}
 local page=pages[suite.settingsChoice]
 if page then page()else suite.settingsChoice=-1 end
end

function ui.openWheelSettings() activeTab[0]=8;suite.wheelChoice=0;ui.m3.iconPicker=nil;open[0]=true end
function ui.players()ui.wheelSettings()end -- Совместимость старых внутренних ссылок на раздел.
function ui.m3.handleEscape()
 if not open[0] or suite.searchOpen or suite.hudMoving or wheel.visible or wheel.input or ctimeMoveMode or capture.kind~='' then return false end
 if not suite.escapeHandled and (suite.escapePending or wasKeyPressed(0x1B)) then suite.escapePending=false;suite.escapeHandled=true;if ui.m3.tokensPopupActive then ui.m3.tokensCloseRequested=true else ui.m3.back()end;return true end
 return false
end
function ui.m3.pollEscape()
 -- Резервный путь: mimgui может поглотить оконное сообщение до обработчика скрипта.
 if capture.kind~=''then suite.escapePending=false;return end
 if not imgui.IsKeyDown(0x1B) and not suite.escapeHeld then suite.escapeHandled=false end
 if imgui.IsKeyPressed(0x1B,false) and not suite.escapeHandled then suite.escapePending=true end
end
function onWindowMessage(msg,key)
 if key~=0x1B then return end
 local owned=open[0] or suite.searchOpen or suite.hudMoving or wheel.visible or wheel.input or ctimeMoveMode
 if msg==0x100 and owned then
  if not suite.escapeHeld then
   suite.escapeHeld=true;suite.escapeHandled=false
   if open[0] and capture.kind=='' and not ctimeMoveMode then suite.escapePending=true end
  end
  consumeWindowMessage(true,false)
 elseif msg==0x101 and suite.escapeHeld then
  suite.escapeHeld=false;suite.escapeHandled=false;consumeWindowMessage(true,false)
 end
end

ui.m3.iconByKey={};for _,entry in ipairs(ui.m3.iconCatalog)do ui.m3.iconByKey[entry[1]]=entry end
wheel.actionIcons.pay=fa.ICON_FA_MONEY_BILL_WAVE;wheel.actionIcons.pass=fa.ICON_FA_ID_CARD;wheel.actionIcons.medcard=fa.ICON_FA_NOTES_MEDICAL;wheel.actionIcons.license=fa.ICON_FA_FILE_ALT;wheel.actionIcons.carpass=fa.ICON_FA_CAR
wheel.actionIcons.medins=fa.ICON_FA_FILE_MEDICAL;wheel.actionIcons.healaddict=fa.ICON_FA_SYRINGE;wheel.actionIcons.healdisease=fa.ICON_FA_PILLS;wheel.actionIcons.givepassport=fa.ICON_FA_PASSPORT
wheel.actionIcons.givenewskey=fa.ICON_FA_KEY;wheel.actionIcons.givearmykey=fa.ICON_FA_KEY;wheel.actionIcons.sellskin=fa.ICON_FA_TSHIRT;wheel.actionIcons.rstats=fa.ICON_FA_CHART_BAR
function wheel.iconFor(action)
 if action and action.iconKey and ui.m3.iconByKey[action.iconKey] then return rawget(fa,'ICON_FA_'..action.iconKey) end
 local cmd=action and ((action.template or ''):match('^/(%w+)') or action.cmd) or ''
 return wheel.actionIcons[cmd] or (action and action.icon) or fa.ICON_FA_BOLT
end
function ui.m3.iconResults(query,category)
 local results={};query=lowerUtf8(query or '')
 for _,entry in ipairs(ui.m3.iconCatalog)do
  if (not category or category=='Все' or entry[3]==category) and (query=='' or lowerUtf8(entry[1]..' '..entry[2]..' '..entry[3]):find(query,1,true))then results[#results+1]=entry end
 end
 return results
end
function ui.m3.openIconPicker(action)
 ui.m3.iconPicker={id=action.id,query=new.char[128](),category='Все'}
end
function ui.m3.iconPickerUi(action)
 local picker=ui.m3.iconPicker
 if ui.m3.backButton('К настройкам сектора')then return end
 ui.heading('Иконка сектора');ui.small('Выбери значок. Он сохранится для этого действия.')
 imgui.SetNextItemWidth(-1);imgui.InputTextWithHint('##nova_icon_query','Поиск: паспорт, машина, врач…',picker.query,128)
 imgui.SetNextItemWidth(-1)
 if imgui.BeginCombo('##nova_icon_category',picker.category)then for _,category in ipairs(ui.m3.iconCategories)do if imgui.Selectable(category,picker.category==category)then picker.category=category end end;imgui.EndCombo()end
 if ui.m3.button(fa.ICON_FA_MAGIC..'  Автоматически по команде',imgui.ImVec2(-1,30))then action.iconKey=nil;suite.dirty();ui.m3.iconPicker=nil;return end
 local results=ui.m3.iconResults(str(picker.query),picker.category);ui.small('Найдено '..#results..' из '..#ui.m3.iconCatalog)
 local viewHeight=math.max(130,math.min(310,imgui.GetContentRegionAvail().y-8))
 imgui.BeginChild('nova_icon_grid',imgui.ImVec2(0,viewHeight),false)
 local width=imgui.GetContentRegionAvail().x;local columns=math.max(1,math.floor((width+6)/46));local cell=math.min(40,math.max(24,width));local origin=imgui.GetCursorPos();local chosen
 if uiFonts.title then imgui.PushFont(uiFonts.title)end
 local firstRow=math.max(0,math.floor((tonumber(imgui.GetScrollY()) or 0)/46)-1)
 local lastRow=firstRow+math.ceil(viewHeight/46)+2
 for i=firstRow*columns+1,math.min(#results,(lastRow+1)*columns)do
  local entry=results[i]
  local col=(i-1)%columns;local row=math.floor((i-1)/columns)
  imgui.SetCursorPos(imgui.ImVec2(origin.x+col*46,origin.y+row*46))
  if action.iconKey==entry[1] then imgui.PushStyleColor(imgui.Col.Button,ui.m3.tonal(true));imgui.PushStyleColor(imgui.Col.Text,ui.accent())end
  if ui.m3.iconButton((rawget(fa,'ICON_FA_'..entry[1]) or fa.ICON_FA_CIRCLE)..'##pick_'..entry[1],cell)then chosen=entry[1]end
  if action.iconKey==entry[1] then imgui.PopStyleColor(2)end
  if imgui.IsItemHovered()then ui.m3.tooltip(entry[2]..'\n'..entry[1]:lower():gsub('_',' '))end
 end
 if uiFonts.title then imgui.PopFont()end
 imgui.SetCursorPos(imgui.ImVec2(origin.x,origin.y+math.ceil(#results/columns)*46));imgui.Dummy(imgui.ImVec2(0,1));imgui.EndChild()
 if chosen then action.iconKey=chosen;suite.dirty();ui.m3.iconPicker=nil end
end
function ui.m3.centered(draw,x,y,text,font,size,maxWidth,color)
 font=font or imgui.GetFont();size=size or font.FontSize or 13
 if maxWidth then text=ui.m3.fit(text,maxWidth*(font.FontSize or size)/size,font)end
 imgui.PushFont(font);local measured=imgui.CalcTextSize(text).x;imgui.PopFont()
 local width=measured*size/(font.FontSize or size)
 ui.m3.textAt(draw,x-width/2,y,text,color or ui.text,font,size)
end
function ui.m3.sectorLabel(title,font,width)
 title=tostring(title or ''):gsub('[\r\n]+',' ')
 local lines={};local line=''
 imgui.PushFont(font)
 for word in title:gmatch('%S+')do
  local candidate=line=='' and word or line..' '..word
  if line~='' and imgui.CalcTextSize(candidate).x>width then lines[#lines+1]=line;line=word else line=candidate end
 end
 if line~=''then lines[#lines+1]=line end;imgui.PopFont()
 if #lines>2 then lines[2]=table.concat(lines,' ',2);for i=#lines,3,-1 do lines[i]=nil end end
 for i,value in ipairs(lines)do lines[i]=ui.m3.fit(value,width,font)end
 return lines
end

end
do
suite.organizationChoice=-1;suite.actionChoice=-1
function ui.m3.centerGlyph(draw,cx,cy,icon,font,size,color)
 font=font or imgui.GetFont();size=size or font.FontSize or 13
 local a,b,c=icon:byte(1,3);local cp=a and (a<128 and a or (a-224)*4096+((b or 128)-128)*64+(c or 128)-128) or 0
 local glyph
 if type(font)~='table' or font.FindGlyph then glyph=font:FindGlyph(cp)end
 if glyph and glyph~=ffi.NULL then
  local scale=size/(font.FontSize or size)
  ui.m3.textAt(draw,cx-(glyph.X0+glyph.X1)*scale/2,cy-(glyph.Y0+glyph.Y1)*scale/2,icon,color,font,size)
 else
  imgui.PushFont(font);local measured=imgui.CalcTextSize(icon);imgui.PopFont()
  ui.m3.textAt(draw,cx-measured.x*size/(font.FontSize or size)/2,cy-size/2,icon,color,font,size)
 end
end
ui.m3.organizationCommands=ui.faction
function ui.uniformSettings()
 ui.heading('Форма и служебный режим')
 local modes={'Автоматически: статус сервера / скин','Я в форме','Гражданская одежда'}
 if imgui.BeginCombo('Режим##org_uniform',modes[wheel.mode[0]+1] or modes[1])then
  for i,title in ipairs(modes)do if imgui.Selectable(title,wheel.mode[0]==i-1)then wheel.mode[0]=i-1;cfg.wheel['mode_'..org.id]=i-1;saveConfig()end end;imgui.EndCombo()
 end
 ui.wrapped('Сейчас: '..(wheel.eligible() and 'фракционные действия' or 'гражданские действия')..' · скин '..wheel.model(),ui.accent())
 local kind=orgTypes[org.id] or 'civil'
 if wheel.skinKind~=kind then wheel.skinKind=kind;wheel.skinBuffer=new.char[256](cfg.wheel['skins_'..kind] or wheel.defaultSkins[kind] or '')end
 ui.small('Запомни текущий скин или укажи номера формы через запятую. Настройка используется круговым меню.')
 imgui.SetNextItemWidth(-1);imgui.InputText('##org_skins',wheel.skinBuffer,256)
 if ui.m3.button(fa.ICON_FA_SAVE..'  Сохранить список формы')then
  local value=str(wheel.skinBuffer)
  if value:find('[^%d,%s]')then toast('Используй номера скинов, запятые и пробелы')else cfg.wheel['skins_'..kind]=value;saveConfig();toast('Список формы сохранён')end
 end
 if ui.m3.button(fa.ICON_FA_USER_CHECK..'  Запомнить текущий скин')then
  local value=str(wheel.skinBuffer);local model=wheel.model();local exists=false
  for id in value:gmatch('%d+')do if tonumber(id)==model then exists=true;break end end
  if exists then toast('Этот скин уже сохранён')elseif model>=0 then
   value=value..(value~='' and ',' or '')..model
   if #value>254 then toast('Список формы заполнен')else cfg.wheel['skins_'..kind]=value;wheel.skinBuffer=new.char[256](value);saveConfig();toast('Скин добавлен в список формы')end
  end
 end
end
function ui.binds()
 if (suite.actionChoice or -1)<0 then
  ui.m3.cardGrid('actions',{{'Бинды','Клавиши, команды и быстрые действия',fa.ICON_FA_KEYBOARD,0},{'Быстрые фразы','Шаблоны сообщений с подстановками',fa.ICON_FA_COMMENT,1},{'РП-сценарии','Последовательности действий и ожиданий',fa.ICON_FA_LIST_OL,2}},function(id)suite.actionChoice=id end);return
 end
 if ui.m3.backButton('К действиям')then return end
 if suite.actionChoice==0 then suite.oldBinds()elseif suite.actionChoice==1 then suite.phrasesUi()else suite.scenariosUi()end
end
function ui.faction()
 if org.id==0 then ui.m3.go(10);return end
 if (suite.organizationChoice or -1)<0 then
  ui.small((orgNames[org.id] or '')..' · ранг '..org.rank..' выбран вручную')
  local entries={{'Действия организации','Команды и их РП-отыгровки',fa.ICON_FA_BUILDING,0},{'Форма и служебный режим','Список скинов и определение формы',fa.ICON_FA_TSHIRT,1},{'Правила и FAQ','Документы твоей организации',fa.ICON_FA_BOOK_OPEN,2},{'Организация и РП','Обновление организации, ранг и задержки',fa.ICON_FA_ID_BADGE,3}}
  if org.rank>=9 then entries[#entries+1]={'Руководство','Команды и отыгровки для рангов 9–10',fa.ICON_FA_CROWN,4}end
  ui.m3.cardGrid('organization',entries,function(id)suite.organizationChoice=id end);return
 end
 if ui.m3.backButton('К моей организации')then return end
 if suite.organizationChoice==0 then ui.factionSection=0;ui.m3.organizationCommands()
 elseif suite.organizationChoice==1 then ui.uniformSettings()
 elseif suite.organizationChoice==2 then ui.rules()
 elseif suite.organizationChoice==3 then ui.orgSettings()
 elseif org.rank>=9 then ui.factionSection=1;ui.m3.organizationCommands()
 else suite.organizationChoice=-1 end
end
local previousBackKind=ui.m3.backKind
function ui.m3.backKind()
 if activeTab[0]==2 and (suite.actionChoice or -1)>=0 then return 'actions'end
 if activeTab[0]==9 and (suite.organizationChoice or -1)>=0 then return 'organization'end
 return previousBackKind()
end
local previousBack=ui.m3.back
function ui.m3.back()
 local kind=ui.m3.backKind()
 if kind=='actions'then suite.actionChoice=-1
 elseif kind=='organization'then suite.organizationChoice=-1
 else previousBack()end
end
function ui.m3.sidebarToggle()
 local width=imgui.GetContentRegionAvail().x;local cursor=imgui.GetCursorPos()
 local diameter=34;local offset=math.max(0,ui.m3.navIconX(width)-diameter/2)
 imgui.SetCursorPos(imgui.ImVec2(cursor.x+offset,cursor.y))
 if ui.m3.iconButton(fa.ICON_FA_BARS..'##sidebar',diameter)then cfg.main.sidebar_collapsed=not cfg.main.sidebar_collapsed;saveConfig()end
 if imgui.IsItemHovered()then ui.m3.tooltip(cfg.main.sidebar_collapsed and 'Развернуть меню' or 'Свернуть меню')end
 imgui.SetCursorPos(imgui.ImVec2(cursor.x,cursor.y+40))
end

end
do
ui.m3.tokenHelp={
 {'{me}','Твоё имя. Например: Air Brake.'},
 {'{name}','Имя выбранного игрока, с пробелами вместо подчёркиваний.'},
 {'{nick}','Ник выбранного игрока в исходном виде, например Dmitry_Focusnik.'},
 {'{id}','ID выбранного игрока. В круговом меню — игрок под прицелом.'},
 {'{org}','Название твоей текущей организации.'},
 {'{rank}','Твой ранг, выбранный вручную в настройках организации.'},
 {'{time}','Текущее локальное время: часы и минуты, например 14:35.'},
 {'{date}','Текущая дата, например 28.11.2026.'},
 {'{value}','Значение, введённое для действия: сумма, цена или параметры сектора.'},
 {'{amount}','То же значение, что {value}; можно использовать для суммы.'}
}
function ui.m3.tokensHelpButton(id)
 if ui.m3.button(fa.ICON_FA_QUESTION_CIRCLE..'  Что означают {скобки}?##'..id,imgui.ImVec2(0,28))then imgui.OpenPopup('nova_tokens_help_'..id)end
 imgui.SetNextWindowSize(imgui.ImVec2(math.min(570,imgui.GetIO().DisplaySize.x-32),0),imgui.Cond.Appearing)
 if imgui.BeginPopup('nova_tokens_help_'..id)then
  ui.m3.tokensPopupActive=true
  ui.heading('Подстановки в шаблонах');ui.small('Скрипт заменяет слова в фигурных скобках перед вставкой или отправкой.')
  imgui.BeginChild('token_reference',imgui.ImVec2(0,math.min(340,imgui.GetIO().DisplaySize.y-180)),false)
  for _,entry in ipairs(ui.m3.tokenHelp)do
   imgui.TextColored(ui.accent(),entry[1]);ui.wrapped(entry[2],ui.text);imgui.Spacing()
  end
  imgui.Separator();ui.heading('Примеры');ui.wrapped('Здравствуйте, {name}. Меня зовут {me}.\n→ Здравствуйте, Dmitry Focusnik. Меня зовут Air Brake.',ui.text)
  ui.wrapped('/pay {id} {value}\n→ /pay 3 500 — если выбраны игрок 3 и сумма 500.',ui.text)
  ui.small('Для {id}, {name}, {nick} сначала выбери игрока. Для {value} или {amount} включи ввод параметров сектора.')
  ui.small('[id], [сумма], [текст] в справочнике команд — пояснения синтаксиса: их нужно заменить самостоятельно. {RRGGBB} — цвет чата, а не подстановка.')
  imgui.EndChild()
  if ui.m3.tokensCloseRequested or ui.m3.button(fa.ICON_FA_CHECK..'  Понятно')then ui.m3.tokensCloseRequested=false;ui.m3.tokensPopupActive=false;imgui.CloseCurrentPopup()end
  imgui.EndPopup()
 end
end

end
-- SHA-256 и атомарная замена через системные библиотеки Windows.
-- Проверка не исполняет загруженный Lua и не требует новых библиотек MoonLoader.
suite.updater={repo='ayghoull/flin-nova',base='https://raw.githubusercontent.com/ayghoull/flin-nova/',busy=false,ready=nil,status='Проверка ещё не выполнялась.',serial=0}
do
 local u=suite.updater
 pcall(ffi.cdef,[[
 long __stdcall BCryptOpenAlgorithmProvider(void**,const uint16_t*,const uint16_t*,unsigned long);
 long __stdcall BCryptGetProperty(void*,const uint16_t*,void*,unsigned long,unsigned long*,unsigned long);
 long __stdcall BCryptCreateHash(void*,void**,void*,unsigned long,void*,unsigned long,unsigned long);
 long __stdcall BCryptHashData(void*,const void*,unsigned long,unsigned long);
 long __stdcall BCryptFinishHash(void*,void*,unsigned long,unsigned long);
 long __stdcall BCryptDestroyHash(void*);
 long __stdcall BCryptCloseAlgorithmProvider(void*,unsigned long);
 int __stdcall MoveFileExA(const char*,const char*,unsigned long);
 ]])
 local loaded,bcrypt=pcall(ffi.load,'bcrypt');u.crypto=loaded and bcrypt or nil
 local function wide(text)local value=ffi.new('uint16_t[?]',#text+1);for i=1,#text do value[i-1]=text:byte(i)end;return value end
 function u.shaFile(path,limit)
  if not u.crypto then return nil,'SHA-256 недоступен' end
  local f=io.open(path,'rb');if not f then return nil,'Файл не найден'end
  local alg=ffi.new('void*[1]');local hash=ffi.new('void*[1]');local object
  local ok,digest,count=pcall(function()
   local c=u.crypto;assert(c.BCryptOpenAlgorithmProvider(alg,wide('SHA256'),nil,0)==0,'SHA-256: provider')
   local length=ffi.new('unsigned long[1]');local result=ffi.new('unsigned long[1]')
   assert(c.BCryptGetProperty(alg[0],wide('ObjectLength'),length,4,result,0)==0,'SHA-256: size')
   assert(length[0]>0 and length[0]<1048576,'SHA-256: object');object=ffi.new('uint8_t[?]',length[0])
   assert(c.BCryptCreateHash(alg[0],hash,object,length[0],nil,0,0)==0,'SHA-256: hash')
   local total=0
   while true do local block=f:read(65536);if not block then break end;total=total+#block
    assert(total<=(limit or 33554432),'Превышен размер файла');assert(c.BCryptHashData(hash[0],block,#block,0)==0,'SHA-256: data')
   end
   local bytes=ffi.new('uint8_t[32]');assert(c.BCryptFinishHash(hash[0],bytes,32,0)==0,'SHA-256: finish')
   local out={};for i=0,31 do out[#out+1]=string.format('%02x',bytes[i])end;return table.concat(out),total
  end)
  f:close();if hash[0]~=nil then pcall(bcrypt.BCryptDestroyHash,hash[0])end;if alg[0]~=nil then pcall(bcrypt.BCryptCloseAlgorithmProvider,alg[0],0)end
  if ok then return digest,count end;return nil,'Не удалось проверить SHA-256'
 end
 function u.move(from,to)
  if ffi.C.MoveFileExA(from,to,9)==0 then return false,'Не удалось заменить файл'end
  return true
 end
end

do
 local u=suite.updater
 cfg.updates=cfg.updates or {};if cfg.updates.enabled==nil then cfg.updates.enabled=true end;if cfg.updates.install==nil then cfg.updates.install=true end
 u.root=getWorkingDirectory()..'\\config\\flin_nova_updates';u.journal=u.root..'\\pending.json';u.startAt=os.time()+15
 function u.integer(value,min,max)return type(value)=='number'and value%1==0 and value>=min and value<=max end
 function u.hex(value,length)return type(value)=='string'and #value==length and not value:find('[^0-9a-f]')end
 function u.path(value)
  if type(value)~='string'or #value>180 or value:find('[^%w_./%-]')or value:find('..',1,true)or value:find('//',1,true)then return false end
  if value=='flin-rp-player-helper.lua'then return true end
  if not value:match('^resource/flin_nova/[%w_./%-]+$')then return false end
  local extension=value:match('%.([%w]+)$');return extension=='ttf'or extension=='png'or extension=='svg'or extension=='txt'or extension=='json'or extension=='bin'
 end
 function u.target(path)if path=='flin-rp-player-helper.lua'then return thisScript().path end;return getWorkingDirectory()..'\\'..path:gsub('/','\\')end
 function u.parent(path)
  local parent=path:match('^(.*)[/\\][^/\\]+$');if not parent then return end;parent=parent:gsub('/','\\')
  local prefix,rest=parent:match('^(%a:\\)(.*)$')
  if not prefix then prefix,rest=parent:match('^(\\\\[^\\]+\\[^\\]+)\\?(.*)$')end
  prefix=prefix or'';rest=rest or parent
  for part in rest:gmatch('[^\\]+')do prefix=prefix..(prefix~=''and prefix:sub(-1)~='\\'and'\\'or'')..part;createDirectory(prefix)end
 end
 function u.exists(path)local f=io.open(path,'rb');if not f then return false end;f:close();return true end
 function u.size(path)local f=io.open(path,'rb');if not f then return end;local size=f:seek('end');f:close();return size end
 function u.read(path,limit)
  local f=io.open(path,'rb');if not f then return end;local data=f:read((limit or 131072)+1);f:close();if not data or #data>(limit or 131072)then return end;return data
 end
 function u.copy(from,to)
  local f=io.open(from,'rb');if not f then return false end;u.parent(to);local out=io.open(to,'wb');if not out then f:close();return false end
  local ok=true;while true do local block=f:read(65536);if not block then break end;if not out:write(block)then ok=false;break end end
  local closed=out:close();f:close();return ok and closed~=nil
 end
 function u.writeJson(path,value)
  local ok,text=pcall(encodeJson,value);if not ok then return false end;u.parent(path);local f=io.open(path..'.tmp','wb');if not f then return false end
  local written=f:write(text);local closed=f:close();if not written or closed==nil then return false end;return u.move(path..'.tmp',path)
 end
 function u.json(path,limit)
  local text=u.read(path,limit);if not text or not text:match('^%s*{')then return end
  local ok,value=pcall(decodeJson,text);if ok and type(value)=='table'then return value end
 end
 function u.index(data)
  if type(data)~='table'or data.schema~=1 or not u.integer(data.build,1,10000000)or type(data.version)~='string'or #data.version>40 or not data.version:match('^%d+%.%d+ Beta$')then return nil,'Неверная версия в индексе'end
  if data.channel~='beta'or not u.hex(data.revision,40)or not u.hex(data.manifest_sha256,64)then return nil,'Неверный индекс обновления'end
  return {build=data.build,version=data.version,channel=data.channel,revision=data.revision,manifest_sha256=data.manifest_sha256}
 end
 function u.manifest(data,index)
  if type(data)~='table'or data.schema~=1 or data.build~=index.build or data.version~=index.version or type(data.files)~='table'or #data.files<1 or #data.files>32 then return nil,'Неверный манифест'end
  local files,seen,total,script={},{},0,false
  for _,entry in ipairs(data.files)do
   if type(entry)~='table'or not u.path(entry.path)or seen[entry.path:lower()]or not u.hex(entry.sha256,64)or not u.integer(entry.bytes,1,8388608)then return nil,'Недопустимый файл обновления'end
   seen[entry.path:lower()]=true;total=total+entry.bytes;if total>33554432 then return nil,'Обновление слишком большое'end
   files[#files+1]={path=entry.path,sha256=entry.sha256,bytes=entry.bytes};if entry.path=='flin-rp-player-helper.lua'then script=true end
  end
  if not script then return nil,'В обновлении нет Lua'end
  table.sort(files,function(a,b)if a.path=='flin-rp-player-helper.lua'then return false elseif b.path=='flin-rp-player-helper.lua'then return true end;return a.path<b.path end)
  local notes=type(data.notes)=='string'and data.notes:sub(1,4000)or''
  return {build=index.build,version=index.version,files=files,notes=notes,revision=index.revision}
 end
 function u.download(url,path,limit,job)
  if job and job==u.cancelledJob then return false,'Загрузка отменена'end
  if url:sub(1,#u.base)~=u.base then return false,'Недопустимый источник'end
  u.parent(path);local done=false;local failed=false;local epoch=u.epoch
  local ok=pcall(downloadUrlToFile,url,path,function(_,status,received,total)
   if epoch~=u.epoch then return end
   local got,full=tonumber(received),tonumber(total);if got and got>limit or full and full>limit then failed=true;done=true end
   if status==6 or status==58 then done=true elseif type(status)=='number'and status<0 then failed=true;done=true end
  end)
  if not ok then return false,'Не удалось начать загрузку'end
  local deadline=os.clock()+45
  while not done and os.clock()<deadline and not suite.async.stopping and epoch==u.epoch do wait(50)end
  if suite.async.stopping or epoch~=u.epoch then return false,'Загрузка отменена'end
  if not done or failed then return false,'Не удалось загрузить обновление. Повтори позже.'end
  wait(50);local size=u.size(path);if not size or size<1 or size>limit then return false,'Ответ сервера пустой или слишком большой'end
  return true
 end
 function u.verifyScript(path,release)
  local text=u.read(path,8388608);if not text or text:sub(1,4)=='\27Lua'then return false,'Ожидался исходный Lua'end
  if not text:find("script_name('FLIN NOVA')",1,true)or not text:find("local APP_VERSION='"..release.version.."'",1,true)then return false,'Название или версия Lua не совпадает'end
  local build=tonumber(text:match('local APP_BUILD%s*=%s*(%d+)'));if build~=release.build then return false,'Номер сборки не совпадает'end
  local compiled=loadfile(path);if not compiled then return false,'Lua не прошёл проверку синтаксиса'end
  return true
 end
 function u.restore(record)
  if type(record)~='table'or record.schema~=1 or type(record.id)~='string'or not record.id:match('^%d+_%d+_%d+$')or type(record.files)~='table'or #record.files>32 then return false end
  local changed=false
  for _,entry in ipairs(record.files)do
   if not u.path(entry.path)or type(entry.existed)~='boolean'or not u.hex(entry.new_sha256,64)or entry.existed and not u.hex(entry.old_sha256,64)then return false end
   local target=u.target(entry.path);local current=u.shaFile(target,8388608)
   if current and current~=entry.new_sha256 and current~=entry.old_sha256 then return false end
   if entry.existed then
    local backup=u.root..'\\backups\\'..record.id..'\\'..entry.path:gsub('/','\\')
    if u.shaFile(backup,8388608)~=entry.old_sha256 then return false end
    if current~=entry.old_sha256 then if not u.copy(backup,target..'.nova-restore')or not u.move(target..'.nova-restore',target)then return false end;if entry.path=='flin-rp-player-helper.lua'then changed=true end end
   elseif current then if current~=entry.new_sha256 or not os.remove(target)then return false end end
  end
  if u.exists(u.journal)and not os.remove(u.journal)then return false end;return true,changed
 end
 function u.recover()
  if not u.exists(u.journal)then return true end
  local record=u.json(u.journal,131072);local ok,changed=u.restore(record)
  if not ok then u.blocked=true;u.status='Незавершённое обновление: автоматический откат не выполнен. Резервная копия сохранена.';return false end
  u.status='Предыдущее незавершённое обновление отменено.';if changed then thisScript():reload();return false end;return true
 end
 function u.stage(release,id,job)
  local root=u.root..'\\staging\\'..id;local entries={}
  for i,entry in ipairs(release.files)do
   if job==u.cancelledJob then return nil,'Загрузка отменена'end
   u.status='Проверка файлов: '..i..' / '..#release.files
   local current=u.shaFile(u.target(entry.path),entry.bytes)
   if current~=entry.sha256 then
    local staged=root..'\\'..entry.path:gsub('/','\\');u.status='Загрузка: '..entry.path
    local ok,why=u.download(u.base..release.revision..'/moonloader/'..entry.path,staged,entry.bytes,job);if not ok then return nil,why end
    local hash,bytes=u.shaFile(staged,entry.bytes);if hash~=entry.sha256 or bytes~=entry.bytes then return nil,'Размер или SHA-256 не совпадает: '..entry.path end
    if entry.path=='flin-rp-player-helper.lua'then local valid,errorText=u.verifyScript(staged,release);if not valid then return nil,errorText end end
    entries[#entries+1]={path=entry.path,sha256=entry.sha256,bytes=entry.bytes,staged=staged}
   end
   wait(0)
  end
  if #entries==0 then return nil,'Файлы уже совпадают с обновлением'end
  return {id=id,release=release,entries=entries}
 end
 function u.install(ready)
  -- Сначала делаем и проверяем все копии. Lua заменяется последним.
  local record={schema=1,id=ready.id,files={}}
  for _,entry in ipairs(ready.entries)do
   if not u.path(entry.path)or u.shaFile(entry.staged,entry.bytes)~=entry.sha256 then return false,'Подготовленные файлы изменились'end
   local target=u.target(entry.path);local existed=u.exists(target);local oldHash
   if existed then
    oldHash=u.shaFile(target,8388608);if not oldHash then return false,'Не удалось прочитать текущую версию'end
    local backup=u.root..'\\backups\\'..ready.id..'\\'..entry.path:gsub('/','\\')
    if not u.copy(target,backup)or u.shaFile(backup,8388608)~=oldHash then return false,'Не удалось проверить резервную копию'end
   end
   record.files[#record.files+1]={path=entry.path,existed=existed,old_sha256=oldHash,new_sha256=entry.sha256}
  end
  if not u.writeJson(u.journal,record)then return false,'Не удалось сохранить журнал обновления'end
  for _,entry in ipairs(ready.entries)do
   local target=u.target(entry.path);u.parent(target)
   local ok=u.move(entry.staged,target)
   if not ok or u.shaFile(target,entry.bytes)~=entry.sha256 then
    local restored=u.restore(record);return false,restored and'Ошибка установки. Предыдущая версия восстановлена.'or'Ошибка установки. Требуется восстановление из резервной копии.'
   end
  end
  if not os.remove(u.journal)then return false,'Не удалось завершить журнал обновления'end
  return true
 end
function u.setAutomatic(enabled)
 cfg.updates.enabled=enabled==true
 if cfg.updates.enabled then
  u.startAt=os.time()+1;u.checkedThisRun=false
  if not u.busy and not u.ready and not u.blocked then u.status='Автообновление включено. Проверка начнётся в фоне.'end
 else
  -- Отменяем незавершённый автоматический сбор/загрузку. Явная ручная
  -- установка продолжает работать и при выключенном автообновлении.
  if u.busy and not u.manualInstall and not u.applying then u.cancelledJob=u.serial;u.epoch=(u.epoch or 0)+1 end
  if u.ready and not u.ready.manual then u.ready=nil end
  if not u.blocked then u.status='Автообновление выключено. Доступны ручная проверка и установка.'end
 end
 saveConfig()
end

 function u.check(manual,install)
  if u.busy or u.ready or u.blocked or(not manual and not cfg.updates.enabled)then return end
  if not u.crypto then u.status='Системная проверка SHA-256 недоступна. Обновление не выполняется.';return end
  u.busy=true;u.serial=u.serial+1;u.epoch=(u.epoch or 0)+1;local job=u.serial;local id=os.time()..'_'..math.floor(os.clock()*1000)..'_'..job
  u.status='Проверка обновлений на GitHub…';u.manual=manual;u.manualInstall=install==true;u.checkedThisRun=true;cfg.updates.last_check=os.time();saveConfig()
  suite.spawn(function()
   local root=u.root..'\\staging\\'..id;local ok,why=u.download(u.base..'main/update.json?nova='..os.time(),root..'\\index.json',16384,job)
   if not ok then u.busy=false;u.status=why;return end
   local index,errorText=u.index(u.json(root..'\\index.json',16384));if not index then u.busy=false;u.status=errorText;return end
   u.latest=index;u.checked=os.time()
   if index.build<=APP_BUILD then u.busy=false;u.available=nil;u.status='Установлена актуальная версия '..APP_VERSION;return end
   local path=root..'\\manifest.json';ok,why=u.download(u.base..index.revision..'/release/manifest.json',path,131072,job)
   if not ok or u.shaFile(path,131072)~=index.manifest_sha256 then u.busy=false;u.status=why or'Контрольная сумма манифеста не совпадает';return end
   local release;release,errorText=u.manifest(u.json(path,131072),index);if not release then u.busy=false;u.status=errorText;return end
   u.notes=release.notes;u.available=release
   if not install and not(cfg.updates.enabled and cfg.updates.install)then u.busy=false;u.status='Доступна '..release.version..'. Можно установить вручную.';return end
   local ready;ready,errorText=u.stage(release,id,job);u.busy=false
   if job==u.cancelledJob then u.status='Автообновление выключено. Загрузка отменена.';return end
   if not ready then u.status=errorText;return end
   ready.manual=install==true;u.ready=ready;u.status='Готова '..release.version..'. Установка после закрытия меню и завершения действий.'
  end,'update')
 end
 function u.safe()
  if sampGetGamestate()~=3 or type(isPlayerPlaying)=='function'and not isPlayerPlaying(PLAYER_HANDLE)then return false end
  if open[0]or wheel.visible or wheel.input or wheel.pending or suite.searchOpen or suite.hudMoving or suite.task or org.busy or org.pending>0 or org.guard.active or net.busy or ctimeMoveMode or capture.kind~=''then return false end
  if sampIsChatInputActive()or sampIsDialogActive()then return false end
  if type(sampIsCursorActive)=='function'and sampIsCursorActive()then return false end
  return true
 end
 function u.tick()
  if u.blocked or u.applying then return end
  if u.ready and(u.ready.manual or(cfg.updates.enabled and cfg.updates.install))and u.safe()then
   u.applying=true;u.busy=true;local ready=u.ready;u.ready=nil
   suite.spawn(function()
    if not u.safe()or(not ready.manual and not(cfg.updates.enabled and cfg.updates.install))then if ready.manual or cfg.updates.enabled then u.ready=ready end;u.applying=false;u.busy=false;return end
    saveConfig();if not suite.save()then u.status='Настройки не сохранены. Установка отложена.';u.ready=ready;u.applying=false;u.busy=false;return end
    local ok,why=u.install(ready);u.applying=false;u.busy=false
    if ok then u.status='Установлена '..ready.release.version;thisScript():reload()
    else u.status=why;u.blocked=u.exists(u.journal)end
   end,'update')
   return
  end
  if not u.busy and not u.ready and cfg.updates.enabled and os.time()>=u.startAt and(not u.checkedThisRun or os.time()-(tonumber(cfg.updates.last_check)or 0)>=3600)then u.check(false,false)end
 end
 function u.ui()
  ui.heading('Обновления FLIN NOVA');ui.small('Установлена '..APP_VERSION..' · GitHub: '..u.repo)
  local enabled=new.bool(cfg.updates.enabled~=false);if imgui.Checkbox('Включить автообновление',enabled)then u.setAutomatic(enabled[0])end
  ui.small(cfg.updates.enabled and'Автообновление включено.'or'Автообновление выключено: фоновой проверки, загрузки и установки нет.')
  if cfg.updates.enabled then
   local install=new.bool(cfg.updates.install~=false);if imgui.Checkbox('Устанавливать найденные версии автоматически',install)then cfg.updates.install=install[0];saveConfig()end
   ui.small('Проверка после запуска и раз в час. Установка после закрытия меню и завершения действий.')
  else ui.small('Кнопки ручной проверки и установки доступны ниже. Настройка сохраняется после перезапуска.')end
  ui.card('nova_update_status',0,120);ui.wrapped(u.status,ui.text);if u.latest then ui.small('Последняя версия: '..u.latest.version)end;ui.endcard()
  if not u.busy and not u.ready and not u.blocked then
   if ui.m3.button(fa.ICON_FA_SYNC_ALT..'  Проверить сейчас')then u.check(true,false)end
   if u.available and u.available.build>APP_BUILD then if ui.primary(fa.ICON_FA_DOWNLOAD..'  Скачать и установить',0,34)then u.check(true,true)end end
  end
  if u.ready then
   if not(cfg.updates.enabled and cfg.updates.install)and not u.ready.manual then
    ui.small('Файлы проверены. Автоустановка выключена.');if ui.primary('Установить после закрытия меню',0,34)then u.ready.manual=true end
   else ui.small('Файлы проверены. Закрой меню для установки; личные настройки сохранятся.')end
  end
  if u.notes and u.notes~=''then imgui.Separator();ui.heading('Что нового');ui.wrapped(u.notes,ui.text)end
  if ui.m3.button(fa.ICON_FA_EXTERNAL_LINK_ALT..'  Открыть GitHub')then ui.openUrl('https://github.com/'..u.repo)end
  ui.small('Перед заменой создаётся резервная копия в moonloader/config/flin_nova_updates/backups. Пароли и конфиги не отправляются на GitHub.')
 end
end

local frame=imgui.OnFrame(function()if not open[0] then ui.m3.openFade=0;return false end;return true end,function()ui.m3.draw()end)
frame.LockPlayer=true;frame.HideCursor=false

local noticeFrame=imgui.OnFrame(function() return notifyText~='' and os.clock()<notifyUntil end,function()
    local size=imgui.GetIO().DisplaySize
    imgui.SetNextWindowPos(imgui.ImVec2(size.x/2,24),imgui.Cond.Always,imgui.ImVec2(.5,0))
    imgui.SetNextWindowBgAlpha(.98)
    imgui.Begin('##helper_notice',nil,imgui.WindowFlags.NoDecoration+imgui.WindowFlags.AlwaysAutoResize+imgui.WindowFlags.NoSavedSettings+imgui.WindowFlags.NoInputs+imgui.WindowFlags.NoFocusOnAppearing)
    imgui.TextColored(ui.accent(),(fa.ICON_FA_BELL or '')..'  '..notifyText)
    imgui.End()
end)
noticeFrame.HideCursor=true
noticeFrame.LockPlayer=false

moveCursorFrame=imgui.OnFrame(function() return ctimeMoveMode end,function() end)
moveCursorFrame.HideCursor=false
moveCursorFrame.LockPlayer=true

local function ctimeMillis()
    if socketOk and socket and type(socket.gettime)=='function' then
        return math.floor((socket.gettime() % 1) * 1000) % 1000
    end
    local value = localClock()
    return math.floor((value - math.floor(value)) * 1000) % 1000
end
local function hexColor(color)
    return string.format('%02X%02X%02X',math.floor(color[0]*255+.5),math.floor(color[1]*255+.5),math.floor(color[2]*255+.5))
end
local function getCtimeFont()
    local index=math.max(1,math.min(#ctimeFontNames,ctimeFontIndex[0]))
    local face=ctimeFontFaces[index] or 'Arial'
    local key=face..':'..tostring(ctimeFontSize[0])..':'..tostring(ctimeFontRevision)
    if key~=ctimeFontKey then
        if ctimeFontHandle then pcall(renderReleaseFont,ctimeFontHandle) end
        local ok,font=pcall(renderCreateFont,face,math.max(10,math.min(48,ctimeFontSize[0])),5)
        if ok then ctimeFontHandle=font else ctimeFontHandle=nil end
        if not ctimeFontHandle and face~='Arial' then
            local fallbackOk,fallbackFont=pcall(renderCreateFont,'Arial',math.max(10,math.min(48,ctimeFontSize[0])),5)
            if fallbackOk then ctimeFontHandle=fallbackFont end
        end
        ctimeFontKey=key
    end
    return ctimeFontHandle
end
local function drawCtime()
    if not ctimeEnabled[0] or sampGetGamestate()~=3 then return end
    local now=os.date('*t')
    local formatIndex=math.max(1,math.min(3,ctimeFormat[0]))
    local clockText
    if formatIndex==1 then
        clockText=string.format('%02d:%02d',now.hour,now.min)
    elseif formatIndex==2 then
        clockText=string.format('%02d:%02d:%02d',now.hour,now.min,now.sec)
    else
        clockText=string.format('%02d:%02d:%02d',now.hour,now.min,now.sec)
    end
    local msText=formatIndex==3 and string.format('.%03d',ctimeMillis()) or ''
    if ctimeMoveMode then
        local x,y=getCursorPos()
        cfg.ctime.x,cfg.ctime.y=math.floor(x),math.floor(y)
    end
    local text='{'..hexColor(ctimeColor)..'}'..clockText
    if msText~='' then text=text..'{'..hexColor(ctimeMsColor)..'}'..msText end
    local font=getCtimeFont()
    if font then
        renderFontDrawText(font,text,tonumber(cfg.ctime.x) or 130,tonumber(cfg.ctime.y) or 727,0xFFFFFFFF)
    end
    if ctimeMoveMode and isKeyJustPressed(0x01) then
        saveConfig()
        ctimeMoveMode=false
        activeTab[0]=6
        open[0]=true
        toast('Положение часов сохранено')
    end
end
local function chatInputScreenPosition()
    local ok,x,y=pcall(function()
        local base=sampGetBase()
        if not base or base==0 then return nil,nil end
        local signature=ffi.string(ffi.cast('const char*',base+0xBABE),16)
        local inputInfoOffset
        local r1=string.char(0xF8,0x03,0x6A,0x00,0x40,0x50,0x51,0x8D,0x4C,0x24,0x0C,0xE8,0x82,0x02,0x01,0x00)
        local r2=string.char(0xF8,0x03,0x6A,0x00,0x40,0x50,0x51,0x8D,0x4C,0x24,0x0C,0xE8,0x62,0x03,0x01,0x00)
        if signature==r1 then
            inputInfoOffset=0x21A0E8
        elseif signature==r2 then
            inputInfoOffset=0x21A0F0
        elseif signature:sub(1,6)==string.char(0xE8,0x2D,0x9A,0x0A,0x00,0x83)
            or signature:sub(1,7)==string.char(0xE8,0x6D,0x9A,0x0A,0x00,0x83,0xC4) then
            inputInfoOffset=0x26E8CC
        else
            return nil,nil
        end
        local inputInfo=memory.getuint32(base+inputInfoOffset)
        if not inputInfo or inputInfo<0x10000 or inputInfo>0x7FFFFFFF then return nil,nil end
        local editBox=memory.getuint32(inputInfo+8)
        if not editBox or editBox<0x10000 or editBox>0x7FFFFFFF then return nil,nil end
        return memory.getuint32(editBox+8),memory.getuint32(editBox+12)
    end)
    if ok then return x,y end
end

calcOverlay=imgui.OnFrame(function()
    return calcPreviewEnabled[0] and sampGetGamestate()==3 and sampIsChatInputActive()
end,function()
    local expression=sampGetChatInputText() or ''
    expression=expression:gsub('^%s+',''):gsub('%s+$','')
    local normalized=expression:gsub(',','.')
    local hasOperator=normalized:find('[+*/]')~=nil or normalized:find('%-',2)~=nil
    if not hasOperator then return end
    local value=calculate(normalized)
    if not value or value~=value or value==math.huge or value==-math.huge then return end
    calcOverlayValue=string.format('%.10g',value)
    local inputX,inputY=chatInputScreenPosition()
    local screenW,screenH=getScreenResolution()
    screenW,screenH=tonumber(screenW) or 1920,tonumber(screenH) or 1080
    if not inputX or not inputY or inputX<=0 or inputY<=0 or inputX>=screenW or inputY>=screenH then
        inputX,inputY=42,340
    end
    imgui.SetNextWindowPos(imgui.ImVec2(math.min(inputX,screenW-150),math.min(inputY+34,screenH-58)),imgui.Cond.Always)
    local flags=imgui.WindowFlags.NoTitleBar+imgui.WindowFlags.NoResize+imgui.WindowFlags.AlwaysAutoResize+imgui.WindowFlags.NoSavedSettings+imgui.WindowFlags.NoFocusOnAppearing+imgui.WindowFlags.NoInputs+imgui.WindowFlags.NoMove
    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding,imgui.ImVec2(7,4))
    imgui.PushStyleVarVec2(imgui.StyleVar.ItemSpacing,imgui.ImVec2(4,1))
    imgui.Begin('##chat_calc_answer',nil,flags)
    imgui.TextColored(imgui.ImVec4(accent[0],accent[1],accent[2],1),u8'Ответ:')
    imgui.Text(u8(calcOverlayValue))
    imgui.End()
    imgui.PopStyleVar(2)
end)
calcOverlay.HideCursor=true
calcOverlay.LockPlayer=false

local function keyLoop()
    if suite.searchOpen or suite.hudMoving or suite.consumed or suite.task or wheel.visible or wheel.input or wheel.attempted then return end
    if ctimeMoveMode and wasKeyPressed(0x1B) then
        if ctimeMoveOrigin then cfg.ctime.x,cfg.ctime.y=ctimeMoveOrigin.x,ctimeMoveOrigin.y end
        ctimeMoveMode=false; activeTab[0]=6; open[0]=true; return
    end
    if ctimeMoveMode then return end
    if capture.kind~='' then
        if wasKeyPressed(0x1B) then capture={kind='',index=0}; return end
        if capture.kind=='bind' and wasKeyPressed(0x2E) then
            cfg.binds['key'..capture.index]=0; saveConfig(); capture={kind='',index=0}; toast('Клавиша сброшена'); return
        end
        for key=0x30,0xFE do
            if wasKeyPressed(key) then
                if capture.kind=='open' then cfg.main.open_key=key
                elseif capture.kind=='wheel' then
                    if key==cfg.main.open_key then toast('Эта клавиша уже открывает хелпер');return end
                    cfg.wheel.key=key
                else cfg.binds['key'..capture.index]=key end
                saveConfig(); capture={kind='',index=0}; toast('Клавиша сохранена'); return
            end
        end
        return
    end
    if not sampIsChatInputActive() and not sampIsDialogActive() then
        if wasKeyPressed(cfg.main.open_key) then open[0]=not open[0] end
        if not open[0] and not ctimeMoveMode then
            for i=1,8 do local key=tonumber(cfg.binds['key'..i]) or 0; if key>0 and key~=cfg.main.open_key and cfg.binds['enabled'..i] and wasKeyPressed(key) then runBind(i) end end
        end
    end
end
function main()
    if not suite.updater.recover()and not suite.updater.blocked then return end
    suite.async.start()
    while not isSampAvailable() do wait(100) end
    local f=io.open(notesPath,'rb')
    if f then local content=f:read(8191) or ''; f:close(); ffi.copy(notes,content,#content) end
    refreshDaily()
    ensureCtimeFonts()
    if legacyOpenCommand and legacyOpenCommand~=cfg.main.open_cmd and type(sampUnregisterChatCommand)=='function' then pcall(sampUnregisterChatCommand,legacyOpenCommand) end
    setOpenCommand(cfg.main.open_cmd or 'nova'); registerBindCommands()
    sampRegisterChatCommand('ctime',function() activeTab[0]=6; open[0]=true end)
    message('Версия '..APP_VERSION..'. Открыть: {C5B6FF}/'..cfg.main.open_cmd..'{FFFFFF} или '..ui.key(cfg.main.open_key))
    if #rules.items==0 then updateRules() end
    sampRegisterChatCommand('rec', reconnectNow)
    sampRegisterChatCommand('flinrc', reconnectNow)
    while true do wait(0); suite.tick(); wheel.tick(); keyLoop(); networkTick(); helperTick(); orgTick(); suite.updater.tick(); drawCtime() end
end











function suite.asyncFault(tag)
 if tag=='update'then suite.updater.busy=false;suite.updater.applying=false;suite.updater.status='Обновление остановлено из-за ошибки. Текущая версия сохранена.';suite.updater.blocked=suite.updater.exists(suite.updater.journal)end
 if tag=='organization' then org.guard.stop();org.pending=0;org.stage=''end
 if tag=='wheel_action' then wheel.pending=false end
 if tag=='prepare_chat' then pendingChat=false end
 if tag=='roleplay' or tag=='scenario' then org.busy=false;if suite.task then suite.task.cancelled=true;suite.task=nil end;rpBypass=false;suite.sending=false end
 if tag=='reconnect' then net.busy=false end
 if tag=='rules' then rules.busy=false;rules.cancel=false;rules.status='Обновление остановлено из-за ошибки Lua. База сохранена.' end
 toast('Действие остановлено из-за ошибки Lua. Подробности в moonloader.log.')
end
function onScriptTerminate(script,quit)
 if script==thisScript() then suite.updater.epoch=(suite.updater.epoch or 0)+1;org.guard.stop();suite.async.stopping=true;suite.async.queue={};suite.cancelTask('Скрипт остановлен');suite.save() end
end
