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
        │
        ▼
O pencerede en çok prop spawn eden → ŞÜPHELİ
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
| False positive: her geçersiz modeli engelle | Sadece crash dalgasıyla eşleşeni şüphele |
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
   Config.CrashThreshold      = 2   -- kaç kişi crash yerse dalga sayılır
   Config.CrashWindowSeconds  = 10  -- kaç saniyelik pencere
   Config.PropLookbackSeconds = 8   -- crash öncesi kaç saniyeye bak
   Config.ActionOnSuspect     = "kick"  -- "kick" | "ban" | "log"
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
→ 14:31:60 – 14:32:08 arası spawn geçmişine bak
```

**Öneri:** Saldırgan genellikle crash prop'u crash'den 2-4 saniye önce spawn eder.
8 saniye iyi bir denge noktasıdır.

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
# → Discord embed gelir
```

---

## Discord Bildirimleri

**Crash Dalgası Tespit:**
```
🚨 CRASH DALGASI TESPİT EDİLDİ
10 saniye içinde 3 oyuncu crash yedi!

💀 Crash Olan Oyuncular
  Player1 (ID:12)
  Player2 (ID:34)
  Player3 (ID:56)

⏱️ Geriye Bakış: 8 saniye

🧱 O Pencerede Prop Spawn Eden:
  BadGuy (ID:7) → 2 prop | Modeller: 0xDEADBEEF, 0x12345678
```

**Şüpheli Tespiti:**
```
🔎 Şüpheli Tespit Edildi
BadGuy crash dalgasından önceki 8 saniye içinde 2 prop spawn etmiş.

👤 BadGuy   🆔 7   🌐 1.2.3.4
🧱 0xDEADBEEF
⚡ KICK
🪪 steam:110000112345
```

---

## Bilinen Kısıtlamalar

1. **Crash önlenemez** — sistem crash'i sadece tespit eder ve sorumlunu bulur.
   Gerçek önleme için sadece whitelist'teki prop'lara spawn izni verin
   (framework seviyesinde).

2. **OneSync olmadan** `entityCreated` çalışmaz → spawn geçmişi dolmaz →
   korelasyon "şüpheli bulunamadı" döner. Crash Discord bildirimleri yine çalışır.

3. **False positive riski:** Crash dalgasından önce prop spawn eden masum bir
   oyuncu da şüpheli görünebilir. `"log"` modunda başlayıp elle inceleyin,
   sonra `"kick"` veya `"ban"` moduna geçin.
