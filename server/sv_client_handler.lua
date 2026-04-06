-- ============================================================
--  server/sv_client_handler.lua
--  Client'ten gelen prop tespit bildirimlerini işler.
--  Bu dosyayı fxmanifest'e ekleyin:
--    server_scripts { ..., 'server/sv_client_handler.lua' }
--
--  GÜVENLİK NOTU:
--  Client verisine güvenilmez! Kötü niyetli bir oyuncu sahte
--  hash göndererek meşru prop'ları kara listeye aldırabilir.
--  Bu yüzden varsayılan olarak sadece loglama yapılır.
--  Config.ClientAutoBlacklist = true ile eski davranış açılabilir.
-- ============================================================

-- ── Rate Limiter ─────────────────────────────────────────────
-- [playerId] = { count = N, resetTime = os.time() + 60 }
local clientReportLimiter = {}

local function IsRateLimited(src)
    local now = os.time()
    local maxPerMinute = Config.ClientReportMaxPerMinute or 5

    if not clientReportLimiter[src] then
        clientReportLimiter[src] = { count = 1, resetTime = now + 60 }
        return false
    end

    local limiter = clientReportLimiter[src]

    -- Pencere süresi dolmuş → sıfırla
    if now >= limiter.resetTime then
        limiter.count = 1
        limiter.resetTime = now + 60
        return false
    end

    -- Limit aşıldı mı?
    limiter.count = limiter.count + 1
    if limiter.count > maxPerMinute then
        return true
    end

    return false
end

-- ── Rate limiter periyodik temizlik ──────────────────────────
Citizen.CreateThread(function()
    while true do
        Citizen.Wait(120000)  -- 2 dakikada bir
        local now = os.time()
        for pid, limiter in pairs(clientReportLimiter) do
            if now >= limiter.resetTime then
                clientReportLimiter[pid] = nil
            end
        end
    end
end)

-- ── Client'ten model hash bildirimini al ─────────────────────
RegisterNetEvent("propProtect:clientDetected")
AddEventHandler("propProtect:clientDetected", function(data)
    local src = tonumber(source)
    if not src or src <= 0 then return end
    if type(data) ~= "table" then return end

    -- Rate limit kontrolü
    if IsRateLimited(src) then
        if Config.LogToConsole then
            print(("^1[PropProtect] Rate limit: %s (ID:%d) çok fazla bildirim gönderiyor!^7")
                :format(GetPlayerName(src) or "?", src))
        end
        return
    end

    local hash    = tonumber(data.modelHash) or 0
    local hashHex = tostring(data.modelHex or "?")
    local reason  = tostring(data.reason or "?"):sub(1, 200)

    if hash == 0 then return end

    local name     = GetPlayerName(src)     or "Bilinmiyor"
    local endpoint = GetPlayerEndpoint(src) or "?"
    local ids      = GetPlayerIdentifiers(src) or {}
    local idStr    = #ids > 0 and table.concat(ids, "\n") or "Bulunamadı"

    print(("^3[PropProtect] Client tespit bildirimi: %s (ID:%d) hash=%s sebep=%s^7")
        :format(name, src, hashHex, reason))

    -- Kara listeye ekleme: sadece Config.ClientAutoBlacklist = true ise
    -- Varsayılan: false (güvenli mod — sadece logla)
    if Config.ClientAutoBlacklist and Config.ModelBlacklist then
        Config.ModelBlacklist[hash] = true
        if Config.LogToConsole then
            print(("^3[PropProtect] Hash %s client bildirimi ile kara listeye eklendi^7"):format(hashHex))
        end
    end

    -- Discord webhook bildirimi
    if Config.Webhook and not Config.Webhook:find("WEBHOOK_ID") then
        local autoBlacklistNote = Config.ClientAutoBlacklist
            and "✅ Kara listeye eklendi"
            or  "📋 Sadece loglandı (admin onayı bekliyor)"

        local payload = json.encode({
            username = "🛡️ Prop Crash Koruma",
            embeds = {{
                title       = "📡 Client Tespit Bildirimi",
                description = string.format("**%s** çevresinde geçersiz bir prop tespit edildi.", name),
                color       = Config.Colors and Config.Colors.warning or 16776960,
                fields = {
                    { name = "👤 Bildiren",     value = name,              inline = true  },
                    { name = "🆔 ID",           value = tostring(src),     inline = true  },
                    { name = "🌐 IP",           value = endpoint,          inline = true  },
                    { name = "🧱 Hash",         value = "`" .. hashHex .. "`", inline = true },
                    { name = "⚠️ Sebep",        value = reason,            inline = true  },
                    { name = "📌 İşlem",        value = autoBlacklistNote, inline = true  },
                    { name = "🪪 Kimlikler",    value = idStr,             inline = false },
                },
                footer = { text = "prop_crash_protector v2 • " .. os.date("%d/%m/%Y %H:%M:%S") },
            }}
        })
        PerformHttpRequest(Config.Webhook, function() end, "POST", payload,
            { ["Content-Type"] = "application/json" })
    end
end)
