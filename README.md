# Kiriş

Kiriş, pano geçmişinizi ve ekran görüntülerinizi bir Mac menü çubuğu panelinde toplar. Ana pencere arama, ayarlar, canlı CPU ve bellek ölçümleri ile yapay zekâ kullanım limitlerini içerir.

## İndirme ve kurulum

[DMG ve ZIP paketleri](https://github.com/birkanalp/kiris-mac/releases/tag/v1.0.0) macOS 14 ve üzeri için Apple silicon ve Intel çalıştırılabilir dosyalarını birlikte içerir. DMG’yi açın ve **Kiriş.app** dosyasını **Uygulamalar** klasörüne taşıyın.

İlk sürüm ad hoc imzalıdır ve Apple noter onayı taşımaz. Sistem politikası nedeniyle açamıyorsanız aşağıdaki kaynak kodu derlemesini kullanabilirsiniz. Sürümde indirilen arşivin bütünlüğü için SHA256SUMS.txt bulunur.

## Günlük kullanım

| İşlem | Kısayol veya konum |
| --- | --- |
| Üst paneli aç | Menü çubuğundaki Kiriş öğesi veya ⌃⌥K |
| Pano geçmişi | ⌘C ile kopyalayın. Panelden bir öğe seçip hedef uygulamada ⌘V yapın. |
| Alan ya da pencere yakala | ⌥⇧4. Pencere seçimi için yakalama sırasında Boşluk tuşuna basın. |
| Ana ekranı yakala | ⌥⇧3 |
| Kayıt sayısını ayarla | Kiriş → Ayarlar. İlk değerler pano için 10 ve ekran görüntüleri için 20. |
| Sistem ölçümlerini gör | Menü çubuğu veya Kiriş → Genel bakış |

Kiriş’in kendi kısayolları için macOS ekran kaydı izni isteyebilir. Otomatik panoya alma açıkken yeni görüntü, mevcut panonun yerini alır. Hedef uygulamanın görsel yapıştırmayı desteklemesi gerekir.

### Mevcut macOS kısayolları

1. **Kiriş → Ayarlar → Klasör yolunu kopyala** düğmesine basın.
2. **⌘⇧5 → Seçenekler → Diğer Konum** ekranını açın. **⇧⌘G → ⌘V** ile klasöre gidin ve konumu seçin.
3. Aynı menüden **Kayan Küçük Resmi Göster** seçimini kapatın. Kiriş çalışırken gelen klasörü izler, yeni çekimleri arşivler ve otomatik kopyalama etkinse panoya alır.

Bu klasöre bırakılan desteklenen görseller arşive aktarıldıktan sonra gelen klasöründen kaldırılır. Arşivde bir dosyayı korumak için onu başka bir klasöre kopyalayın. Geçmişin en eski öğeleri belirlediğiniz sınır aşıldığında arşivden düşer.

### Yapay zekâ hesapları

- **Codex.** [Codex CLI](https://developers.openai.com/codex/cli/) kurun. Kiriş → Yapay zekâ limitleri → Codex altında **Oturum aç** düğmesi sağlayıcının komutunu Terminal’de açar. ChatGPT hesabınızla girişten sonra **Yenile**’yi seçin. Kiriş, [Codex App Server](https://developers.openai.com/codex/app-server) üzerinden yalnızca hesabın bildirdiği limit pencerelerini okuyabilir.
- **Claude Code.** [Claude Code CLI](https://code.claude.com/docs/en/setup) kurun. **Oturum aç** ve ardından **Veri paylaşımını etkinleştir** seçeneklerini kullanın. Claude Code’u yeniden başlatın. Uygun abonelikteki ilk yanıttan sonra [durum satırı](https://code.claude.com/docs/en/statusline) 5 saatlik veya haftalık limiti iletir. Kiriş mevcut durum satırı ayarınız varsa onu korur. Var olan kendi durum satırı betiğiniz Claude JSON verisini zaten alıyorsa aynı veriyi `"/Applications/Kiriş.app/Contents/MacOS/Kiris" --claude-statusline` komutuna standart girdiden de aktarabilirsiniz.

## Yerel veriler

Kiriş kayıtlarını `~/Library/Application Support/Kiris/` altında tutar. Dosya başvuruları özgün konumu gösterir. Şifre yöneticilerinin gizli/geçici olarak işaretlediği pano verileri atlanır. Kiriş kendisi pano içeriğini, ekran görüntülerini ya da Claude oturum verisini internete göndermez. Sağlayıcıların kendi oturum açma ve kota işlemleri kendi araçlarıyla gerçekleşir.

## Kaynaktan derleme

Xcode ya da Xcode Command Line Tools bulunan Mac’te proje klasöründen çalıştırın:

```sh
bash scripts/build.sh
bash scripts/package.sh
```

Birinci komut iki mimariyi derler, uygulama paketini doğrular ve yerel testleri çalıştırır. İkincisi DMG, ZIP ve sağlama toplamlarını `dist/` altında hazırlar. Developer ID Application imzası için `SIGN_IDENTITY` ile derleyin. Apple noter onayı için paketleme sırasında hazırlanmış Anahtar Zinciri profilinin adını `NOTARY_PROFILE` ile verin.

## Referanslar

[ClipBoardLine](https://github.com/orkunisitmak/clipboardline) ve [Tendedero](https://github.com/orkunisitmak/tendedero) kullanım senaryosu referanslarıdır. Kiriş’in kodu ve arayüzü bu proje için geliştirildi.
