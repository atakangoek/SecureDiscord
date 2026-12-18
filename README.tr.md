<!-- Dil / Language: [English](README.md) · **Türkçe** -->

# SecureDiscord

Discord'u engelleyen ağlarda, Windows üzerinde Discord'a yeniden erişin — **VPN olmadan**.
SecureDiscord, Discord'un *nasıl* engellendiğini teşhis eder ve uygun yerel çözümü uygular:
DNS düzeyindeki engeller için şifreli DNS, SNI/DPI düzeyindeki engeller için yerel
DPI-desync (paket yeniden şekillendirme). Hiçbir trafik uzaktaki bir sunucuya
tünellenmez; trafiğiniz kendi ağ bağlantınız üzerinden gider.

> [!IMPORTANT]
> **Sorumlu kullanın.** Bu araç, söz konusu ağda kullanmaya yetkili kişiler içindir
> (örn. ağ sizindir veya ağ/BT yöneticileri VPN dışı atlatmaya izin verir) ve eğitim
> ile araştırma amaçlıdır. Sansür atlatma bulunduğunuz yerde yasalarla düzenlenmiş
> olabilir ve bir ağın kurallarını atlamak kullanım politikasını ihlal edebilir.
> **Size uygulanan yasaları ve politikaları bilmek ve bunlara uymak sizin
> sorumluluğunuzdadır.** Hiçbir garanti verilmeden olduğu gibi sunulur (bkz. LICENSE).
> Bir çekirdek paket-filtre sürücüsü (WinDivert) yükler; yönetilen/kurumsal bir
> bilgisayarda önce bunun kabul edilebilir olduğunu doğrulayın.

## Uygulama (Arayüz)

SecureDiscord'u kullanmanın en kolay yolu taşınabilir arayüzdür:

- **`SecureDiscord.exe`** (bir [Sürümden](../../releases)) — çift tıklayın; kendini
  yükseltir (UAC) ve pencereyi açar. Veya derlemeden kaynaktan çalıştırmak için
  **`SecureDiscord.cmd`** dosyasına çift tıklayın.
- **Tek düğme** atlatmayı açar/kapatır.
- **"Her zaman açık (Windows ile başlat)"** bir açılış görevi kaydeder; böylece her
  yeniden başlatmadan sonra geri gelir.
- İlk açtığınızda **çalışan bir stratejiyi otomatik bulur**, ve ağın filtrelemesi
  değişirse **"Stratejiyi yeniden bul"** yenisini bulur.
- Discord alan adlarıyla sınırlıdır (`discord-hostlist.txt`), böylece diğer
  trafiğinize dokunmaz.

Arayüz dili: Windows diliniz Türkçe ise otomatik Türkçe olur (veya
`SECUREDISCORD_LANG=tr` ortam değişkeniyle zorlayın).

**Taşınabilir:** klasörün tamamını (`zapret\` dahil) herhangi bir yere — USB belleğe,
başka bir bilgisayara — kopyalayıp çalıştırın. Kendi klasörünü bulur, bu yüzden
boşluk içeren yollar sorun değildir. Hedef makinede yine de **yönetici** hakları
gerekir (WinDivert sürücüsünü yüklemek için) ve paketteki `.exe`/sürücü imzasızdır,
bu nedenle SmartScreen veya antivirüs ilk çalıştırmada uyarabilir.

## Engelleme nasıl çalışır (ve bu nasıl yardımcı olur)

| Engel türü | Belirti | SecureDiscord'un çözümü |
|---|---|---|
| **DNS** | `discord.com` çözülmüyor veya yanlış/çöp IP'ye çözülüyor | Şifreli DNS (DoH): sorgular görülemez veya sahtelenemez |
| **SNI / DPI** | DNS çözülüyor ama TLS el sıkışması ada göre **sıfırlanıyor** | `winws` (zapret) TLS ClientHello'yu yerel olarak yeniden şekillendirir; DPI adı eşleştiremez |
| **IP** | Sunucu IP'sine erişilemiyor | Röle/VPN olmadan çözülemez — kapsam dışı |

Teşhisi çalıştırın; betikler hangi durumda olduğunuzu söyler.

## İçerilen yöntemler

- **zapret / `winws`** — en güçlü DPI-desync; modern SNI tabanlı engellerin çözümü
  (Türkiye/Rusya tarzı Discord filtrelemesi dahil). *Önerilen.*
- **GoodbyeDPI** — daha hafif bir DPI-desync aracı; basit filtrelerde çalışır.
- **Şifreli DNS (cloudflared ile DoH)** — yalnızca DNS düzeyindeki engeller için.

## Hızlı başlangıç

> Windows 10/11 ve PowerShell gerektirir. DPI yöntemleri **yönetici** hakları
> gerektirir (WinDivert sürücüsünü yüklemek için).

```powershell
# 1. Üçüncü taraf araçları indir + sağlama ile doğrula (repoda tutulmaz)
.\Fetch-Tools.ps1

# 2. YÜKSELTİLMİŞ bir PowerShell'de: ağınız için çalışan bir zapret stratejisi bul
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
.\Test-Zapret.ps1

# 3. Kazanan stratejiyi kalıcı yap (Test-Zapret'in yazdırdığı argümanları yapıştır)
.\Install-Zapret.ps1 -WinwsArgs "<2. adımdaki --wf-tcp=... satırı>"
```

Sonra Discord'u açın. Geri almak için: `.\Uninstall-Zapret.ps1` (yükseltilmiş).

## Güvenlik ve güven

SecureDiscord yalnızca betiklerden oluşur — asıl ağ ikili dosyaları **resmi
kaynaklarından indirilir ve indirme sırasında doğrulanır**, böylece ne çalıştığını
denetleyebilirsiniz:

- **zapret** ikilileri **bol-van'ın resmi yayımlanmış SHA-256** değerleriyle denetlenir.
- **GoodbyeDPI** sabitlenmiş bir **SHA-256** ile denetlenir.
- İkili dosyalar **git tarafından yok sayılır** ve asla işlenmez. (Bir çekirdek
  sürücüsünü repoya koymak GitHub/antivirüs taramalarını tetikleyebilir; indir-ve-doğrula
  bunu önler.)
- Not: antivirüs, DPI araçlarını / WinDivert'i "hacktool/PUA" yanlış-pozitifi olarak
  işaretleyebilir. Kodu ve sağlamaları inceleyin; yalnızca içiniz rahatsa istisna ekleyin.

## Sürüm oluşturma

Bir GitHub Actions iş akışı (`.github/workflows/release.yml`) taşınabilir paketi
otomatik oluşturur: ikilileri indirir + doğrular, `SecureDiscord-GUI.ps1` dosyasını
**PS2EXE** ile `SecureDiscord.exe` olarak derler, her şeyi bir zip'te toplar ve bir
sürüm etiketinde **GitHub Sürümü** yayımlar.

Sürüm çıkarmak için:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

Veya **Actions** sekmesinden iş akışını elle çalıştırın (sürüm oluşturmadan zip'i
yapıt olarak yükler).

## Teşekkürler

Başkalarının emeği üzerine kuruludur — lütfen onları destekleyin:
- [zapret](https://github.com/bol-van/zapret) — bol-van
- [GoodbyeDPI](https://github.com/ValdikSS/GoodbyeDPI) — ValdikSS
- [WinDivert](https://github.com/basil00/WinDivert) — basil00
- [cloudflared](https://github.com/cloudflare/cloudflared) — Cloudflare

## Lisans

MIT (yalnızca betikler) — bkz. [LICENSE](LICENSE). Üçüncü taraf araçlar kendi
lisanslarını korur.
