-- ============================================================
--  prop_crash_protector v2 – config.lua
-- ============================================================

Config = {}

-- ── Discord ──────────────────────────────────────────────────
Config.Webhook = "https://discord.com/api/webhooks/WEBHOOK_ID/WEBHOOK_TOKEN"

Config.Colors = {
    danger  = 15548997,  -- kırmızı
    warning = 16776960,  -- sarı
    success = 3066993,   -- yeşil
    info    = 3447003,   -- mavi
}

-- ── Crash Korelasyon Penceresi ───────────────────────────────
-- Bir "crash dalgası" sayılması için:
--   → Config.CrashWindowSeconds içinde en az Config.CrashThreshold
--     oyuncu "crash" nedeniyle drop edilmiş olmalı
Config.CrashThreshold      = 2    -- kaç kişi crash yerse dalga sayılır
Config.CrashWindowSeconds  = 10   -- kaç saniyelik pencere

-- Prop geçmişi: crash dalgasından kaç saniye öncesine bakılır?
Config.PropLookbackSeconds = 8    -- "5-8 saniye önce kim prop spawnladı?"

-- ── Aksiyon ─────────────────────────────────────────────────
-- "kick"  → şüpheliyi kick et
-- "ban"   → anında ban (DropPlayer)
-- "log"   → sadece logla / Discord bildir, aksiyon alma
Config.ActionOnSuspect = "kick"

-- ── Entity Takip Listesi ─────────────────────────────────────
-- Sunucu tarafında entityCreating/entityCreated ile yakalanan
-- prop spawn'larını kaç saniye hafızada tut?
Config.SpawnHistoryTTL = 30   -- saniye

-- ── Kara Liste (her zaman anında sil + raporla) ──────────────
Config.ModelBlacklist = {
    -- Bilinen crash prop hash'lerini buraya ekleyin (joaat ile)
    -- [joaat("prop_crash_test")] = true,
}

-- ── Beyaz Liste (hiç dokunma) ────────────────────────────────
Config.ModelWhitelist = {
    -- [joaat("prop_benim_custom_propu")] = true,
}

-- ── Client Bildirim Rate Limit ───────────────────────────────
-- Bir oyuncunun dakikada gönderebileceği maksimum client tespit bildirimi
Config.ClientReportMaxPerMinute = 5

-- Client bildirimleri kara listeye otomatik eklensin mi?
-- false → sadece logla + Discord bildir (güvenli mod, önerilir)
-- true  → eski davranış: hash'i otomatik kara listeye al (manipülasyon riski!)
Config.ClientAutoBlacklist = false

-- ── Anomali Tespiti ──────────────────────────────────────────
-- Şüpheli puanlama: crash olan oyuncuları şüpheli listesinden çıkar
-- ve ortalama spawn sayısından sapma bazlı skor hesapla
Config.AnomalyMultiplier = 2.0  -- ortalamadan kaç kat fazla spawn → şüpheli

-- ── Konsol Loglama ───────────────────────────────────────────
Config.LogToConsole    = true
Config.LogAllSpawns    = false  -- her prop spawn'ını logla (debug)
