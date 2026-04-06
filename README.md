# prop_crash_protector v2

## Temel Fikir

Client'e spawn iznin vermek crash'in kendisidir.
Bu yüzden sistem **spawn'ı engellemez**, **crash korelasyonu** yapar:

```
playerDropped (reason: "crash")
        │
        ▼
crashEvents[] sliding window'a ekle
        │
        ▼
Son 10 saniyede ≥ 2 crash? → CRASH DALGASI
        │
        ▼
spawnHistory[] içinde crash öncesi 8 saniyeye bak
(crash olan oyuncuları hariç tut)
        │
        ▼
Anomali puanlama: ortalamadan ≥2x sapma → ŞÜPHELİ
        │
        ▼
Discord embed + kick/ban
```

---

## Neden Bu Yaklaşım Daha İyi?

| Eski Yaklaşım | v2 (Bu Script) |
|---|---|
| Prop spawn'ına izin ver → client crash alır | Crash sinyalini izle → geriye dön |
| Client validasyonuna güven | Server-side korelasyon (manipüle edilemez) |
| False positive: her geçersiz modeli engelle | Anomali puanlama ile sadece sapma göstereni şüphele |
| Client verisiyle direkt kara liste | Rate-limited client bildirimi + admin onayı |
| Geçici engelleme | Kalıcı kara listeye alabilirsin |

---

## Kurulum

1. Klasörü `resources/` altına koy
2. `server.cfg`:
   ```
   ensure prop_crash_protector
   ```
3. `config.lua` düzenle:
   ```lua
   Config.Webhook             = "https://discord.com/api/webhooks/..."
   Config.CrashThreshold      = 2      -- kaç kişi crash yerse dalga sayılır
   Config.CrashWindowSeconds  = 10     -- kaç saniyelik pencere
   Config.PropLookbackSeconds = 8      -- crash öncesi kaç saniyeye bak
   Config.ActionOnSuspect     = "kick" -- "kick" | "ban" | "log"
   Config.AnomalyMultiplier   = 2.0    -- ortalamadan kaç kat fazla → şüpheli
   Config.ClientAutoBlacklist = false  -- client hash'i otomatik kara listeye almasın
   Config.ClientReportMaxPerMinute = 5 -- client bildirim rate limiti
   ```

> **OneSync gereklidir** (`entityCreated` event'i için)

---

## Config Parametreleri

### CrashThreshold + CrashWindowSeconds
```
Saldırgan 1 prop spawn eder → 3 oyuncu 8 saniyede crash alır

CrashThreshold = 2, CrashWindowSeconds = 10
→ 3 ≥ 2 → DALGA TETİKLENİR ✓
```

### PropLookbackSeconds
```
Crash olayı: 14:32:08
PropLookback: 8 saniye
→ 14:32:00 – 14:32:08 arası spawn geçmişine bak
```

**Öneri:** Saldırgan genellikle crash prop'u crash'den 2-4 saniye önce spawn eder.
8 saniye iyi bir denge noktasıdır.

### AnomalyMultiplier (Yeni)
```
Penceredeki oyuncular:
  Player1: 1 prop (normal oyuncu)
  Player2: 1 prop (normal oyuncu)
  BadGuy:  5 prop

Ortalama: (1+1+5)/3 = 2.33
BadGuy skoru: 5 / 2.33 = 2.14
AnomalyMultiplier = 2.0
→ 2.14 ≥ 2.0 → ANORMAL ⚠️ → Aksiyon al
→ Player1 ve Player2 skoru < 2.0 → Normal → Aksiyon ALMA
```

### ClientAutoBlacklist (Yeni)
```
false (varsayılan, önerilir):
  Client geçersiz prop tespit etti → sadece logla + Discord bildir
  Admin onayı ile elle kara listeye ekle

true (eski davranış, riskli):
  Client hash gönderdi → otomatik kara listeye al
  ⚠️ Kötü niyetli oyuncu sahte hash spam yapabilir!
```

### ClientReportMaxPerMinute (Yeni)
```
Oyuncu başına dakikada maksimum client tespit bildirimi.
Varsayılan: 5
Aşıldığında bildirimler görmezden gelinir + konsola uyarı yazılır.
```

---

## Admin Komutları (Sunucu Konsolu / RCON)

```
prophistory          → Son prop spawn geçmişini listele
crashlog             → Son crash olaylarını listele
simcrash [name]      → Test: sahte crash eventi enjekte et
```

### Test Senaryosu:
```bash
# Konsoldan:
simcrash Saldirgan1
simcrash Saldirgan2
# → 2 crash 10 saniye içinde → korelasyon çalışır
# → prop geçmişinde o anki oyuncular bulunur
# → anomali puanlama çalışır
# → Discord embed gelir
```

---

## Discord Bildirimleri

**Crash Dalgası Tespit:**
```
🚨 CRASH DALGASI TESPİT EDİLDİ
10 saniye içinde 3 oyuncu crash yedi!
Ortalama spawn: 1.5 | Anomali eşiği: ×2.0

💀 Crash Olan Oyuncular
  Player1 (ID:12)
  Player2 (ID:34)
  Player3 (ID:56)

⏱️ Geriye Bakış: 8 saniye

🧱 O Pencerede Prop Spawn Eden:
  BadGuy (ID:7) → 5 prop (skor: 3.3) ⚠️ ANORMAL | Modeller: 0xDEADBEEF, 0x12345678
  NormalGuy (ID:9) → 1 prop (skor: 0.7) | Modeller: 0xABCDEF00
```

**Şüpheli Tespiti:**
```
🔎 Şüpheli Tespit Edildi
BadGuy crash dalgasından önceki 8 saniye içinde 5 prop spawn etmiş.
Anomali skoru: 3.3 (eşik: ×2.0)

👤 BadGuy   🆔 7   🌐 1.2.3.4
🧱 0xDEADBEEF
⚡ KICK
🪪 steam:110000112345
```

**Anomali Eşiği Aşılmadı (yeni bildirim):**
```
ℹ️ Anomali Eşiği Aşılmadı
Crash dalgası tespit edildi ama hiçbir oyuncu anomali eşiğini aşmadı.
En yüksek skor: 1.2 (eşik: ×2.0)
```

---

## Güvenlik Önlemleri

1. **Client Event Rate Limiting:** `propProtect:clientDetected` event'i oyuncu başına
   dakikada max 5 bildirimle sınırlandırılmıştır. Spam/abuse engellenir.

2. **Client Verisi Kara Listeye Doğrudan Eklenmez:** Varsayılan olarak
   (`Config.ClientAutoBlacklist = false`) client bildirimleri sadece loglanır.
   Kötü niyetli oyuncuların sahte hash göndererek meşru prop'ları engellemesi önlenir.

3. **Korelasyon Sırası:** Spawn geçmişi temizliği korelasyondan **sonra** yapılır.
   Böylece saldırgan kendisi disconnect olsa bile verileri korelasyona dahil edilir.

4. **Crash Tespiti:** Sadece gerçek crash sebepleri ("crash", "game crashed") sayılır.
   Normal çıkışlar (disconnect, quit, kicked) ve belirsiz sebepler ("exiting")
   false positive riski nedeniyle hariç tutulur.

---

## Bilinen Kısıtlamalar

1. **Crash önlenemez** — sistem crash'i sadece tespit eder ve sorumlunu bulur.
   Gerçek önleme için sadece whitelist'teki prop'lara spawn izni verin
   (framework seviyesinde).

2. **OneSync olmadan** `entityCreated` çalışmaz → spawn geçmişi dolmaz →
   korelasyon "şüpheli bulunamadı" döner. Crash Discord bildirimleri yine çalışır.

3. **False positive riski:** Anomali puanlama sistemi riski azaltır ama tamamen
   ortadan kaldırmaz. `"log"` modunda başlayıp anomali eşiğini ayarlayın,
   sonra `"kick"` veya `"ban"` moduna geçin.
