# Tidemark

[English](README.md) · **Türkçe**

Tidemark, Mac'inizdeki uygulamaların güncel olup olmadığını denetleyen ücretsiz ve açık kaynak bir macOS uygulamasıdır. Nelerin değiştiğini gösterir, güncelleyebildiklerini hemen günceller ve bir uygulamaya ancak denetim bunu gerçekten kanıtladığında "güncel" der.

Tidemark, Max Langer'ın [Latest][1] uygulamasına dayanır. Ayrıntılar aşağıdaki [Teşekkürler](#teşekkürler) bölümünde.

![Tidemark: kimin kurduğuna göre gruplanmış güncellemeler ve bir uygulamadaki yenilikler](docs/screenshot-tr.png)

## Neleri denetler

- **Sparkle kullanan uygulamalar** – uygulamanın kendi Sparkle beslemesini okur (yalnız kararlı kanallar) ve güncellemeyi yerinde kurabilir.
- **Kendi güncelleyicisi olan uygulamalar** – VS Code tabanlı uygulamalar (`product.json`) ve electron-builder ile yapılmış Electron uygulamaları (`app-update.yml`, genel ve GitHub sağlayıcıları). Tidemark yeni sürümü gösterir ve güncellemeyi yapması için uygulamayı açar.
- **Homebrew cask'leri** – Homebrew'in gerçekten yönettiği cask'leri denetler ve güncellemeyi Homebrew üzerinden çalıştırabilir.
- **Mac App Store uygulamaları** – Apple'ın herkese açık sorgu hizmetiyle karşılaştırılır. Güncellemelerini App Store kurar: uygulamanın yanındaki ok onun App Store sayfasını, tek bir bağlantı da hepsi için App Store'un Güncellemeler sayfasını açar. Tidemark, App Store'un kendi otomatik güncellemelerinin açık olup olmadığını da gösterir.
- **GitHub sürümleri** – diğer her uygulama bir GitHub deposuna bağlanabilir. Bir sürümde açıkça bu Mac'e uyan tek bir indirme varsa (disk görüntüsü, zip ya da tar arşivi) Tidemark onu yerinde kurar; yoksa sürüm sayfasını açar.

Bunların hiçbirinin denetleyemediği uygulamalar, Homebrew kullansanız da kullanmasanız da herkese açık Homebrew kataloğuyla karşılaştırılır. Katalogda daha yeni bir sürüm varsa uygulama "Muhtemelen Eski" bölümünde görünür. Bu yalnız bir ipucudur: Tidemark buna dayanarak hiçbir şey kurmaz ve yalnız listeyi indirir, yani uygulamalarınızın adları Mac'inizden çıkmaz.

## Latest'ten farkları

- VS Code, Cursor ve Electron uygulamaları için üretici güncelleme beslemeleri.
- Menü çubuğu simgesi, zamanlanmış arka plan denetimleri ve bildirimler.
- Homebrew ile yalnız denetim değil, güncelleme de.
- GitHub sürümlerini yerinde kurma; önce indirilenin aynı uygulama, daha yeni sürüm ve aynı geliştiricinin imzasını taşıdığı denetlenir.
- Güncellemeden önce yer varsa yedek, güncelleme geçmişi ve önceki sürüme dönmek için "Geri Al".
- İsteğe bağlı otomatik kurulum: kapalı, yalnız seçtiğiniz uygulamalar ya da hariç tuttuklarınız dışında tüm uygun uygulamalar.
- "Güncel" yalnız bunu kanıtlayan bir taramadan sonra gösterilir. Başarısız ya da yarım kalan taramalar öyle bildirilir; bir tarama ya da Homebrew güncellemesi sonsuza kadar takılı kalamaz.
- Sürüm biçimi koruması: sürümlerini uygulamadan farklı numaralandıran bir Homebrew cask'i (örneğin yıla göre) yanlış bir güncelleme göstermez.
- "Bu Sürümü Atla", çıkış tarihi olmayan sürümler için ilk görülme tarihi ve gösterilen sürüme denk gelen GitHub sürüm notları.
- Sade bir SwiftUI arayüzü: kimin kurduğuna göre gruplanan güncellemeler, sürümlerin hemen altında yenilikler, gözden kaçanlar için genel bakış, açık ve koyu mod, daha iyi kontrast ve VoiceOver etiketleri.
- Uygulama içinden App Store güncellemesi kurma ve ayrıcalıklı kurulum yardımcısı kaldırıldı.
- Açık bir uygulamanın kapanması gerekiyorsa önce sorar; isterseniz siz kapatınca günceller.
- Atlanan sürümler, bekletilen güncellemeler ve yoksayılan uygulamalar Ayarlar'da listelenir ve geri getirilebilir.
- İndirilen dosyanın imzasını doğruladıktan sonra kendini günceller.
- 500'ü aşkın birim testi.

## Kurulum

Tidemark için macOS 26 ya da daha yenisi gerekir; Apple Silicon ve Intel Mac'lerde çalışır.

En son sürümü [Sürümler][5] sayfasından indirin, disk görüntüsünü açın ve Tidemark'ı Uygulamalar klasörüne sürükleyin. Tidemark Developer ID ile imzalıdır ve Apple tarafından onaylanmıştır (notarized).

Tidemark'ı kaynak koddan da derleyebilirsiniz.

### Kaynak koddan derleme

Xcode 26 ya da daha yenisi gerekir.

```bash
git clone https://github.com/tnalbant/tidemark.git
```

`Latest.xcodeproj` dosyasını açın, `Latest` şemasını seçin, *Signing & Capabilities* altında kendi geliştirici ekibinizi seçin ve *Build and Run*'a basın. Proje ve modül, özgün projenin geçmişi kolay izlenebilsin diye `Latest` adını korur; derlenen uygulama `Tidemark.app`'tir.

## Sorun giderme

Bir uygulama güncellenemezse Tidemark nedenini sistem günlüğüne `com.tnalbant.Tidemark` alt sistemi altında yazar. Bunu Konsol uygulamasında ya da komut satırında okuyabilirsiniz:

```bash
log show --last 1h --predicate 'subsystem == "com.tnalbant.Tidemark"'
```

## Çeviriler

İngilizce ve Türkçe tamdır. Diğer diller [Weblate][2] üzerindeki Latest topluluk çevirilerinden gelir; Tidemark'ta eklenen metinler çevrilene kadar orada İngilizce görünür.

## Katkıda bulunma

Hata bildirimleri ve pull request'ler [Issues][3] bölümünde memnuniyetle karşılanır.

## Teşekkürler

Tidemark, Max Langer'ın 2017'den beri geliştirdiği ve sürdürdüğü [Latest][1] uygulamasının değiştirilmiş bir sürümüdür; pek çok katkıcının kodunu ve çevirisini içerir. Hepsine teşekkürler!

Tidemark, diğer uygulamaların güncelleme beslemelerini okumak için [Sparkle][4] kullanır.

## Lisans

Tidemark, Latest ile aynı lisans olan [GNU Genel Kamu Lisansı v3.0](LICENSE.md) ile lisanslanmıştır.

- Telif hakkı © 2017–2026 Max Langer ve Latest katkıcıları
- Telif hakkı © 2026 tnalbant (Tidemark'taki değişiklikler)

[1]:	https://github.com/mangerlahn/Latest
[2]:	https://hosted.weblate.org/engage/latest/
[3]:	https://github.com/tnalbant/tidemark/issues
[4]:	https://sparkle-project.org
[5]:	https://github.com/tnalbant/tidemark/releases/latest
