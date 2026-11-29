# Latest tasarım yönleri

Bu klasör, uygulama koduna dokunmadan karşılaştırmak için hazırlanmış üç etkileşimli HTML mockup'u içerir. Kullanıcı **Quiet Pro** yönünü seçti; ilk turun yapısal eksikleri geri bildirildikten sonra lavanta palet, sidebar başlığı/filtreleri, ayrı sürüm kartı ve ayrı not kartı ikinci turda uygulandı. Gerçek uygulama içeriği ve AppKit yapısı korunmuştur.

| Boyut | Quiet Pro | Command Center | Luminous |
|---|---|---|---|
| Duygu | Sakin, premium, güven veren | Yoğun, hızlı, profesyonel | Şık, görsel, macOS odaklı |
| Yoğunluk | Orta | Yüksek | Orta |
| Ana aksiyon | Net ama abartısız | Sürekli görünür | Güçlü görsel odak |
| Liste tarama | Rahat | Çok hızlı | Dengeli |
| En iyi kullanım | Günlük kullanım, sade tercih | Çok uygulama yöneten kullanıcı | Görsel kaliteyi önemseyen kullanıcı |
| AppKit uygulama maliyeti | Düşük–orta | Orta | Orta–yüksek |

## Öneri

**Quiet Pro** ana yön olarak önerilir. Mevcut `NSSplitViewController` yapısını korurken en düşük riskle en büyük görsel yükseltmeyi sağlar. İstenirse Luminous'taki sürüm geçiş kartı ve hafif vurgu bu yönle birleştirilebilir.

Command Center daha çok “güç kullanıcısı” hissi verir; küçük metinlerin okunabilirliği için daha büyük minimum pencere gerekir.

## Açma

macOS'ta:

```bash
open sketches/001-quiet-pro/index.html
open sketches/002-command-center/index.html
open sketches/003-luminous/index.html
```

Her mockup'ta satır seçimi, arama/filtre, tema değişimi ve aksiyon geri bildirimi bulunur.
