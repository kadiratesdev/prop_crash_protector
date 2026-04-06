-- ============================================================
--  prop_crash_protector v2 – client/cl_watcher.lua
--
--  Client'in görevi:
--  → Spawn YAPMAK değil, GÖZLEMLEMEk.
--  → Kendi çevresinde aniden beliren prop'ları izle.
--  → IsModelInCdimage / IsModelValid ile hızla doğrula.
--  → Geçersiz prop görülürse: sil + sunucuya hash bildir.
--
--  ÖNEMLİ: Client crash'i engel olamaz (prop zaten geldi).
--  Bu katman SADECE server'ın kaçırdığı durumlar için
--  ek veri sağlar ve hash kara listeye alınmasını hızlandırır.
-- ============================================================

local lastReported = {}  -- [hash] = timestamp; spam önleme

local function HashHex(hash)
    if not hash or hash == 0 then return "0x00000000" end
    if hash < 0 then hash = hash + 4294967296 end
    return string.format("0x%08X", hash)
end

-- ── Periyodik gözlem: çevredeki prop'ları tara ───────────────
Citizen.CreateThread(function()
    while true do
        Citizen.Wait(3000)  -- 3 saniyede bir tara

        local objects = GetGamePool("CObject")
        if not objects then goto continue end

        for _, obj in ipairs(objects) do
            if not DoesEntityExist(obj) then goto nextObj end

            local hash = GetEntityModel(obj)
            if not hash or hash == 0 then goto nextObj end

            -- Beyaz listede mi?
            if Config.ModelWhitelist and Config.ModelWhitelist[hash] then
                goto nextObj
            end

            local inCd    = IsModelInCdimage(hash)
            local isValid = IsModelValid(hash)

            if not inCd or not isValid then
                -- Yeni mi? Son 30 saniyede rapor etmedik mi?
                local now = GetGameTimer()
                if not lastReported[hash] or (now - lastReported[hash]) > 30000 then
                    lastReported[hash] = now

                    local reason = (not inCd and "CD image'da yok") or
                                   (not isValid and "IsModelValid=false") or
                                   "Bilinmiyor"

                    -- Sunucuya bildir (sadece bilgi amaçlı; server kara listeye alabilir)
                    TriggerServerEvent("propProtect:clientDetected", {
                        modelHash = hash,
                        modelHex  = HashHex(hash),
                        reason    = reason,
                    })

                    -- Kendi tarafımızda görünmesini engelle
                    if NetworkGetEntityOwner(obj) == PlayerId() then
                        SetEntityAsMissionEntity(obj, true, true)
                        DeleteObject(obj)
                    end
                end
            end

            ::nextObj::
        end

        ::continue::
    end
end)

-- ── Client tespitini sunucuda işle ───────────────────────────
-- (Bu NetEvent server/sv_main.lua'da kayıtlı olmalı)
-- Sunucu tarafı bu veriyi kara listeye otomatik ekleyebilir

AddEventHandler("onClientResourceStart", function(res)
    if res ~= GetCurrentResourceName() then return end
    print("^2[PropProtect-CL] Gözlem modu aktif^7")
end)
