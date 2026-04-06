-- ============================================================
--  prop_crash_protector v2 – server/sv_main.lua
--
--  ÇALIŞMA MANTIĞI
--  ───────────────
--  1) entityCreating  → her yeni entity'yi yakala; eğer owner'ı
--     bir oyuncuysa {playerId, modelHash, timestamp} kaydet.
--     Kara listede ise CancelEvent() ile anında iptal et.
--
--  2) playerDropped   → reason içinde "crash" kelimesi var mı?
--     Varsa bir "crash olayı" olarak sliding window'a ekle.
--
--  3) Crash Korelasyonu (her playerDropped sonrası tetiklenir):
--     Son CrashWindowSeconds içinde kaç crash olayı var?
--     ≥ CrashThreshold ise → "crash dalgası" ilan et.
--
--  4) Crash Dalgası → PropLookbackSeconds öncesine ait spawn
--     geçmişine bak. Hangi oyuncu o pencerede prop spawn etti?
--     → Şüpheli listesi oluştur → aksiyon + Discord embed.
-- ============================================================

-- ────────────────────────────────────────────────────────────
--  VERİ YAPILARI
-- ────────────────────────────────────────────────────────────

-- Prop spawn geçmişi: zaman damgalı kayıtlar
-- { time=os.time(), playerId=X, modelHash=Y, entityId=Z }
local spawnHistory = {}

-- Crash olayları: { time=os.time(), playerId=X, name=Y, reason=Z }
local crashEvents = {}

-- Şüpheli başına ihlal sayacı (bu oturum boyunca)
local suspectStrikes = {}  -- [playerId] = count

-- Aynı "dalga" için ikinci kez aksiyon alma
local lastWaveTime = 0

-- ────────────────────────────────────────────────────────────
--  YARDIMCI FONKSİYONLAR
-- ────────────────────────────────────────────────────────────

local function GetNow()
    return os.time()
end

local function Log(msg)
    if Config.LogToConsole then
        print("^3[PropProtect]^7 " .. msg)
    end
end

local function HashHex(hash)
    if not hash or hash == 0 then return "0x00000000" end
    -- Lua'da işaretli 32-bit → işaretsiz hex
    if hash < 0 then hash = hash + 4294967296 end
    return string.format("0x%08X", hash)
end

local function GetPlayerInfo(src)
    src = tonumber(src)
    local ids = GetPlayerIdentifiers(src) or {}
    local idStr = #ids > 0 and table.concat(ids, "\n") or "Bulunamadı"
    return {
        name     = GetPlayerName(src) or "Bilinmiyor",
        endpoint = GetPlayerEndpoint(src) or "?",
        idStr    = idStr,
    }
end

-- ── Discord webhook ──────────────────────────────────────────
local function SendWebhook(color, title, description, fields)
    if not Config.Webhook or Config.Webhook:find("WEBHOOK_ID") then return end

    local embedFields = {}
    for _, f in ipairs(fields or {}) do
        table.insert(embedFields, {
            name   = tostring(f.name),
            value  = tostring(f.value),
            inline = f.inline or false,
        })
    end

    local payload = json.encode({
        username   = "🛡️ Prop Crash Koruma",
        embeds = {{
            title       = title,
            description = description,
            color       = color,
            fields      = embedFields,
            footer      = {
                text = "prop_crash_protector v2 • " .. os.date("%d/%m/%Y %H:%M:%S")
            },
        }}
    })

    PerformHttpRequest(Config.Webhook, function(httpCode)
        if httpCode ~= 204 and Config.LogToConsole then
            print(("^1[PropProtect] Webhook HTTP hatası: %d^7"):format(httpCode))
        end
    end, "POST", payload, { ["Content-Type"] = "application/json" })
end

-- ── Eski kayıtları temizle ───────────────────────────────────
local function PurgeOldRecords()
    local now = GetNow()
    local newHistory = {}
    for _, rec in ipairs(spawnHistory) do
        if (now - rec.time) <= Config.SpawnHistoryTTL then
            table.insert(newHistory, rec)
        end
    end
    spawnHistory = newHistory

    local newCrashes = {}
    for _, ev in ipairs(crashEvents) do
        if (now - ev.time) <= math.max(Config.CrashWindowSeconds, 60) then
            table.insert(newCrashes, ev)
        end
    end
    crashEvents = newCrashes
end

-- ── Crash dalgasından önceki prop spawn'larını bul ───────────
-- crashedPlayerIds: crash olan oyuncuları şüpheli listesinden çıkarmak için
local function FindSuspectsForWave(waveTime, crashedPlayerIds)
    local windowStart = waveTime - Config.PropLookbackSeconds
    local windowEnd   = waveTime  -- dalganın başlangıç anına kadar

    -- Crash olan oyuncuları hızlı arama için set'e çevir
    local crashedSet = {}
    for _, pid in ipairs(crashedPlayerIds or {}) do
        crashedSet[pid] = true
    end

    -- O pencerede prop spawn eden oyuncular
    local suspects = {}  -- [playerId] = { count=N, models={...} }
    local totalSpawns = 0
    local playerCount = 0

    for _, rec in ipairs(spawnHistory) do
        if rec.time >= windowStart and rec.time <= windowEnd then
            -- Crash olan oyuncuları şüpheli listesinden çıkar
            -- (kurbanlar genelde saldırgan değildir)
            if not crashedSet[rec.playerId] then
                if not suspects[rec.playerId] then
                    suspects[rec.playerId] = { count = 0, models = {}, score = 0 }
                    playerCount = playerCount + 1
                end
                suspects[rec.playerId].count = suspects[rec.playerId].count + 1
                totalSpawns = totalSpawns + 1
                table.insert(suspects[rec.playerId].models, rec.modelHash)
            end
        end
    end

    -- ── Anomali Puanlama ──────────────────────────────────────
    -- Ortalama spawn sayısından sapma bazlı skor hesapla
    -- Skor = (oyuncunun spawn sayısı) / (ortalama spawn sayısı)
    -- Skor > Config.AnomalyMultiplier → anormal aktivite
    if playerCount == 0 then
        return suspects, 0
    end

    local avgSpawns = totalSpawns / playerCount
    local anomalyMultiplier = Config.AnomalyMultiplier or 2.0

    for pid, data in pairs(suspects) do
        if avgSpawns > 0 then
            data.score = data.count / avgSpawns
            data.isAnomaly = data.score >= anomalyMultiplier
        else
            -- Pencerede spawn varsa ama ortalama 0 ise (olası değil ama savunmacı kontrol)
            data.score = 0
            data.isAnomaly = false
        end
    end

    -- Tek oyuncu spawn etmişse → başka referans noktası yok → doğrudan anormal say
    if playerCount == 1 then
        for _, data in pairs(suspects) do
            if data.count > 0 then
                data.score = data.count  -- mutlak spawn sayısı skor olarak
                data.isAnomaly = true
            end
        end
    end

    return suspects, avgSpawns
end

-- ── Şüpheliye aksiyon uygula ────────────────────────────────
local function ActOnSuspect(playerId, reason)
    local src = tonumber(playerId)
    suspectStrikes[src] = (suspectStrikes[src] or 0) + 1

    if Config.ActionOnSuspect == "ban" then
        DropPlayer(src, "Crash prop saldırısı tespit edildi: " .. reason)
    elseif Config.ActionOnSuspect == "kick" then
        DropPlayer(src, "Anormal prop aktivitesi tespit edildi: " .. reason)
    end
    -- "log" → aksiyon yok
end

-- ── Ana korelasyon motoru ────────────────────────────────────
local function RunCrashCorrelation()
    local now = GetNow()
    PurgeOldRecords()

    -- Son CrashWindowSeconds içindeki crash olaylarını say
    local recentCrashes = {}
    for _, ev in ipairs(crashEvents) do
        if (now - ev.time) <= Config.CrashWindowSeconds then
            table.insert(recentCrashes, ev)
        end
    end

    local crashCount = #recentCrashes
    Log(("Korelasyon çalıştı: son %ds içinde %d crash olayı"):format(
        Config.CrashWindowSeconds, crashCount))

    if crashCount < Config.CrashThreshold then
        return  -- Dalga yok
    end

    -- Aynı dalga için çift aksiyon engeli (10 saniye)
    if (now - lastWaveTime) < 10 then
        Log("Dalga zaten işlendi, atlanıyor.")
        return
    end
    lastWaveTime = now

    -- En erken crash zamanını "dalga başlangıcı" olarak al
    local waveStartTime = recentCrashes[1].time
    for _, ev in ipairs(recentCrashes) do
        if ev.time < waveStartTime then waveStartTime = ev.time end
    end

    Log(("!!! CRASH DALGASI TESPİT EDİLDİ: %d crash, dalga başlangıcı: %s"):format(
        crashCount, os.date("%H:%M:%S", waveStartTime)))

    -- Crash olan oyuncuların listesi
    local crashedNames = {}
    local crashedPlayerIds = {}
    for _, ev in ipairs(recentCrashes) do
        table.insert(crashedNames, string.format("%s (ID:%d)", ev.name, ev.playerId))
        table.insert(crashedPlayerIds, ev.playerId)
    end

    -- Şüphelileri bul (crash olan oyuncuları hariç tut + anomali puanla)
    local suspects, avgSpawns = FindSuspectsForWave(waveStartTime, crashedPlayerIds)

    local suspectLines = {}
    local topSuspectId = nil
    local topSuspectScore = 0

    for pid, data in pairs(suspects) do
        local modelList = {}
        local seen = {}
        for _, h in ipairs(data.models) do
            if not seen[h] then
                seen[h] = true
                table.insert(modelList, HashHex(h))
            end
        end
        local pName = GetPlayerName(tonumber(pid)) or "Bilinmiyor"
        local anomalyTag = data.isAnomaly and " ⚠️ ANORMAL" or ""
        table.insert(suspectLines, string.format(
            "**%s** (ID:%d) → %d prop (skor: %.1f)%s | Modeller: %s",
            pName, pid, data.count, data.score, anomalyTag, table.concat(modelList, ", ")
        ))
        -- En yüksek anomali skoruna göre şüpheli seç
        if data.score > topSuspectScore then
            topSuspectScore = data.score
            topSuspectId    = pid
        end
    end

    -- ── Discord: Crash dalgası raporu ──
    SendWebhook(
        Config.Colors.danger,
        "🚨 CRASH DALGASI TESPİT EDİLDİ",
        string.format(
            "**%d saniye içinde %d oyuncu crash yedi!**\nOtomatik korelasyon şüpheli prop spawn'larını inceliyor.\nOrtalama spawn: **%.1f** | Anomali eşiği: **×%.1f**",
            Config.CrashWindowSeconds, crashCount, avgSpawns, Config.AnomalyMultiplier or 2.0
        ),
        {
            {
                name   = "💀 Crash Olan Oyuncular",
                value  = table.concat(crashedNames, "\n"),
                inline = false,
            },
            {
                name   = "⏱️ Geriye Bakış Penceresi",
                value  = string.format("Crash öncesi **%d saniye**", Config.PropLookbackSeconds),
                inline = true,
            },
            {
                name   = "🧱 O Pencerede Prop Spawn Eden",
                value  = #suspectLines > 0
                    and table.concat(suspectLines, "\n")
                    or  "⚠️ O pencerede prop spawn kaydı bulunamadı (spawn geçmişi boş olabilir)",
                inline = false,
            },
        }
    )

    -- Şüpheli yoksa veya anomali yoksa çık
    if not topSuspectId then
        Log("Şüpheli bulunamadı, aksiyon alınmıyor.")
        return
    end

    -- Anomali kontrolü: en yüksek skorlu şüpheli gerçekten anormal mi?
    local topSuspectData = suspects[topSuspectId]
    if not topSuspectData.isAnomaly then
        Log(("Şüpheli %s (ID:%d) bulundu ama anomali eşiğini aşmıyor (skor: %.1f < %.1f). Aksiyon alınmıyor."):format(
            GetPlayerName(tonumber(topSuspectId)) or "?", topSuspectId, topSuspectData.score, Config.AnomalyMultiplier or 2.0))

        SendWebhook(
            Config.Colors.info,
            "ℹ️ Anomali Eşiği Aşılmadı",
            string.format(
                "Crash dalgası tespit edildi ama hiçbir oyuncu anomali eşiğini aşmadı.\nEn yüksek skor: **%.1f** (eşik: **×%.1f**)",
                topSuspectData.score, Config.AnomalyMultiplier or 2.0
            ),
            {}
        )
        return
    end

    -- ── En yüksek anomali skorlu şüpheliye aksiyon ──
    local info = GetPlayerInfo(topSuspectId)
    local suspectModels = {}
    local seen2 = {}
    for _, h in ipairs(topSuspectData.models) do
        if not seen2[h] then seen2[h] = true; table.insert(suspectModels, HashHex(h)) end
    end

    Log(("ŞÜPHELİ: %s (ID:%d) → %d prop spawn, anomali skoru: %.1f"):format(
        info.name, topSuspectId, topSuspectData.count, topSuspectData.score))

    SendWebhook(
        Config.Colors.warning,
        "🔎 Şüpheli Tespit Edildi",
        string.format(
            "**%s** kilitlendi — crash dalgasından önceki **%d saniye** içinde **%d prop** spawn etmiş.\nAnomali skoru: **%.1f** (eşik: **×%.1f**)",
            info.name, Config.PropLookbackSeconds, topSuspectData.count,
            topSuspectData.score, Config.AnomalyMultiplier or 2.0
        ),
        {
            { name = "👤 Oyuncu",        value = info.name,                              inline = true  },
            { name = "🆔 Server ID",     value = tostring(topSuspectId),                 inline = true  },
            { name = "🌐 IP",            value = info.endpoint,                          inline = true  },
            { name = "🧱 Spawn Edilen",  value = table.concat(suspectModels, "\n"),      inline = false },
            { name = "⚡ Uygulanan İşlem",value = Config.ActionOnSuspect:upper(),        inline = true  },
            { name = "🪪 Kimlikler",     value = info.idStr,                             inline = false },
        }
    )

    ActOnSuspect(topSuspectId,
        string.format("Crash dalgası öncesi %d prop spawn, anomali skoru: %.1f (%s)",
            topSuspectData.count, topSuspectData.score, table.concat(suspectModels, ",")))
end

-- ────────────────────────────────────────────────────────────
--  ENTITY CREATING – Spawn geçmişini doldur + kara liste
-- ────────────────────────────────────────────────────────────
AddEventHandler("entityCreating", function(handle)
    -- entityCreating'de GetEntityModel çalışmaz; model hash'e
    -- entityCreated'da erişiriz. Bu event'i kara liste için kullanmak
    -- yerine entityCreated + CancelEvent kombinasyonu kullanıyoruz.
    -- (Bkz. aşağıdaki entityCreated handler'ı)
end)

AddEventHandler("entityCreated", function(entity)
    -- Sadece objeleri (prop) ilgilendir
    if GetEntityType(entity) ~= 3 then return end

    local modelHash = GetEntityModel(entity)
    if not modelHash or modelHash == 0 then return end

    -- Sahibi kim?
    local owner = NetworkGetEntityOwner(entity)
    if not owner or owner <= 0 then return end  -- sunucu spawn'ı → atla

    -- Beyaz liste → kaydet, dokunma
    if Config.ModelWhitelist[modelHash] then
        if Config.LogAllSpawns then
            Log(("Whitelist prop: %s — oyuncu: %d"):format(HashHex(modelHash), owner))
        end
        -- Yine de tarih kaydına al (korelasyon için)
        table.insert(spawnHistory, {
            time      = GetNow(),
            playerId  = owner,
            modelHash = modelHash,
            entityId  = entity,
        })
        return
    end

    -- Kara liste → anında sil + raporla
    if Config.ModelBlacklist[modelHash] then
        Log(("KARA LİSTE eşleşmesi: %s — oyuncu: %d — entity siliniyor"):format(
            HashHex(modelHash), owner))
        DeleteEntity(entity)

        local info = GetPlayerInfo(owner)
        SendWebhook(
            Config.Colors.danger,
            "🚫 Kara Listeli Prop Engellendi",
            string.format("**%s** kara listeli bir prop spawn etmeye çalıştı.", info.name),
            {
                { name = "👤 Oyuncu",    value = info.name,              inline = true },
                { name = "🆔 ID",        value = tostring(owner),        inline = true },
                { name = "🌐 IP",        value = info.endpoint,          inline = true },
                { name = "🧱 Model",     value = HashHex(modelHash),     inline = true },
                { name = "🪪 Kimlikler", value = info.idStr,             inline = false },
            }
        )
        ActOnSuspect(owner, "Kara listeli model: " .. HashHex(modelHash))
        return
    end

    -- Normal prop → geçmişe kaydet
    table.insert(spawnHistory, {
        time      = GetNow(),
        playerId  = owner,
        modelHash = modelHash,
        entityId  = entity,
    })

    if Config.LogAllSpawns then
        Log(("Prop kaydedildi: %s — oyuncu: %d"):format(HashHex(modelHash), owner))
    end
end)

-- ────────────────────────────────────────────────────────────
--  PLAYER DROPPED – Crash tespiti & korelasyon tetikleyici
-- ────────────────────────────────────────────────────────────
AddEventHandler("playerDropped", function(reason)
    local src    = tonumber(source)
    local name   = GetPlayerName(src) or "Bilinmiyor"
    local lReason = reason and reason:lower() or ""

    -- "Crash" kelimesini içeriyor mu?
    --  FiveM crash nedenleri şunları içerebilir:
    --   "Game crashed: ...", "crash", "timeout" (timeout crash değildir)
    --  NOT: "exiting" kaldırıldı — Alt+F4 veya normal çıkışlarda da dönebilir
    --       ve false positive crash dalgalarına neden olabilir.
    local isCrash = lReason:find("crash") ~= nil

    -- Sadece gerçek crash'leri say; normal disconnect'leri atla
    -- "Disconnected", "Quit", "Kicked" → crash değil
    local isCleanExit = lReason:find("disconnected") ~= nil
                     or lReason:find("quit") ~= nil
                     or lReason:find("kicked") ~= nil
                     or lReason:find("connecting to another server") ~= nil

    if isCleanExit then return end  -- Temiz çıkış → korelasyona dahil etme

    if isCrash then
        Log(("CRASH DROP: %s (ID:%d) | Sebep: %s"):format(name, src, reason))

        table.insert(crashEvents, {
            time     = GetNow(),
            playerId = src,
            name     = name,
            reason   = reason,
        })

        -- ÖNEMLİ: Korelasyonu spawn geçmişi temizlenmeden ÖNCE çalıştır.
        -- Aksi halde saldırgan kendisi crash/disconnect olursa
        -- spawn geçmişi silinir ve korelasyon şüpheli bulamaz.
        RunCrashCorrelation()
    end

    -- Temizlik: ayrılan oyuncunun verilerini sil
    -- (korelasyondan SONRA yapılır — böylece saldırganın verileri kaçırılmaz)
    suspectStrikes[src] = nil
    spawnHistory = (function()
        local out = {}
        for _, r in ipairs(spawnHistory) do
            if r.playerId ~= src then table.insert(out, r) end
        end
        return out
    end)()
end)

-- ────────────────────────────────────────────────────────────
--  PERİYODİK TEMİZLİK (her 60 saniyede bir)
-- ────────────────────────────────────────────────────────────
Citizen.CreateThread(function()
    while true do
        Citizen.Wait(60000)
        PurgeOldRecords()
        Log(("Temizlik: %d spawn kaydı, %d crash kaydı mevcut"):format(
            #spawnHistory, #crashEvents))
    end
end)

-- ────────────────────────────────────────────────────────────
--  BAŞLANGIÇ
-- ────────────────────────────────────────────────────────────
AddEventHandler("onResourceStart", function(res)
    if res ~= GetCurrentResourceName() then return end
    Log("^2Prop Crash Koruma Sistemi v2 aktif!")
    Log(("Dalga eşiği: %d crash / %ds | Geriye bakış: %ds | Aksiyon: %s"):format(
        Config.CrashThreshold, Config.CrashWindowSeconds,
        Config.PropLookbackSeconds, Config.ActionOnSuspect))

    SendWebhook(
        Config.Colors.success,
        "✅ Sistem Başlatıldı",
        "Prop crash koruma sistemi v2 çevrimiçi.",
        {
            { name = "🎯 Eşik",         value = Config.CrashThreshold .. " crash / " .. Config.CrashWindowSeconds .. "s", inline = true },
            { name = "⏪ Geriye Bakış", value = Config.PropLookbackSeconds .. " saniye",                                   inline = true },
            { name = "⚡ Aksiyon",      value = Config.ActionOnSuspect:upper(),                                            inline = true },
        }
    )
end)

-- ────────────────────────────────────────────────────────────
--  ADMİN KOMUTLARI (sadece sunucu konsolundan)
-- ────────────────────────────────────────────────────────────
RegisterCommand("prophistory", function(src)
    if src ~= 0 then return end
    print("=== Son Prop Spawn Geçmişi ===")
    local now = GetNow()
    for _, rec in ipairs(spawnHistory) do
        local age  = now - rec.time
        local pName = GetPlayerName(tonumber(rec.playerId)) or "Bilinmiyor"
        print(string.format("  [%ds önce] %s (ID:%d) → %s",
            age, pName, rec.playerId, HashHex(rec.modelHash)))
    end
    print(string.format("Toplam: %d kayıt", #spawnHistory))
end, true)

RegisterCommand("crashlog", function(src)
    if src ~= 0 then return end
    print("=== Son Crash Olayları ===")
    local now = GetNow()
    for _, ev in ipairs(crashEvents) do
        local age = now - ev.time
        print(string.format("  [%ds önce] %s (ID:%d) → %s",
            age, ev.name, ev.playerId, ev.reason))
    end
    print(string.format("Toplam: %d olay", #crashEvents))
end, true)

RegisterCommand("simcrash", function(src, args)
    -- Test amaçlı: elle crash eventi enjekte et
    if src ~= 0 then return end
    local fakeName = args[1] or "TestPlayer"
    table.insert(crashEvents, {
        time     = GetNow(),
        playerId = 9999,
        name     = fakeName,
        reason   = "Game crashed: simulated",
    })
    print("^3[PropProtect] Simüle crash eklendi. Korelasyon çalıştırılıyor...^7")
    RunCrashCorrelation()
end, true)
