-- ============================================================
--  server/sv_client_handler.lua
--  Client'ten gelen prop tespit bildirimlerini işler.
--  Bu dosyayı fxmanifest'e ekleyin:
--    server_scripts { ..., 'server/sv_client_handler.lua' }
-- ============================================================

-- Client'ten model hash bildirimini al
RegisterNetEvent("propProtect:clientDetected")
AddEventHandler("propProtect:clientDetected", function(data)
    local src = tonumber(source)
    if not src or src <= 0 then return end
    if type(data) ~= "table" then return end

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

    -- Dinamik kara listeye ekle (bu oturum için)
    -- Gerçek bir ban sistemi için DB entegrasyonu öneririz
    if Config.ModelBlacklist then
        Config.ModelBlacklist[hash] = true
    end

    -- Discord webhook bildirimi
    if Config.Webhook and not Config.Webhook:find("WEBHOOK_ID") then
        local payload = json.encode({
            username = "🛡️ Prop Crash Koruma",
            embeds = {{
                title       = "📡 Client Tespit Bildirimi",
                description = string.format("**%s** çevresinde geçersiz bir prop tespit edildi.", name),
                color       = Config.Colors and Config.Colors.warning or 16776960,
                fields = {
                    { name = "👤 Bildiren",     value = name,     inline = true  },
                    { name = "🆔 ID",           value = tostring(src), inline = true },
                    { name = "🌐 IP",           value = endpoint, inline = true  },
                    { name = "🧱 Hash",         value = "`" .. hashHex .. "`", inline = true },
                    { name = "⚠️ Sebep",        value = reason,   inline = true  },
                    { name = "🪪 Kimlikler",    value = idStr,    inline = false },
                },
                footer = { text = "prop_crash_protector v2 • " .. os.date("%d/%m/%Y %H:%M:%S") },
            }}
        })
        PerformHttpRequest(Config.Webhook, function() end, "POST", payload,
            { ["Content-Type"] = "application/json" })
    end
end)
