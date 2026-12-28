# Design System Master: TransumMap Jabodetabek

Dokumen ini menjadi sumber kebenaran visual untuk seluruh layar dan komponen TransumMap di Android (React Native + Expo). Jika tersedia file halaman khusus di `design-system/transummap/pages/<halaman>.md`, aturan halaman tersebut menimpa bagian terkait pada dokumen ini.

Identitas Proyek: TransumMap Jabodetabek
Kategori: Peta Transportasi Publik dan Navigasi Komuter (Android Mandiri)
Kepadatan Tata Letak: 7/10 (Standar Informasi Padat untuk Komuter)
Dukungan Tema: Otomatis Terang dan Gelap mengikuti tema sistem HP (`useColorScheme()`)

---

## 1. Arah Visual dan Gaya Antarmuka

TransumMap memakai gaya Flat Modern yang bersih, fokus pada keterbacaan peta, dan tidak kaku. Peta tampil penuh layar (full-bleed) sebagai kanvas utama, sementara kontrol navigasi melayang secara ringan di atas peta dan detail informasi muncul lewat bottom sheet bertingkat.

Prinsip inti tampilan:
- Prioritaskan kejelasan peta dan warna jalur 6 moda. Permukaan kartu dan panel memakai latar netral agar warna koridor TransJakarta, KRL, MRT, LRT Jakarta, LRT Jabodebek, dan Mikrotrans langsung terbaca.
- Tema gelap memakai latar slate gelap (`#0B1120` dan `#111827`) agar nyaman di mata saat komuter malam dan hemat daya OLED tanpa terlihat datar.
- Tema terang memakai latar netral terang (`#F8FAFC` dan `#FFFFFF`) dengan garis tepi halus (`#CBD5E1`) agar batas kartu tetap tegas di bawah sinar matahari.
- Hindari bayangan berlapis berat atau efek 3D. Gunakan perbedaan lapisan permukaan, border tipis 1dp, dan elevasi ringan Android secukupnya.
- Jangan mengandalkan warna saja untuk menyampaikan status. Selalu pasangkan warna moda atau status dengan label teks singkat dan ikon vektor.

---

## 2. Token Warna Semantik (Kontras WCAG >= 4.5:1)

Seluruh warna wajib diimpor dari `src/theme/tokens.ts` lewat `getThemeTokens(scheme)`. Komponen tidak boleh menulis nilai hex warna acak secara langsung.

### Tema Terang (Light)

| Peran Token | Nilai Hex | Penggunaan |
|---|---|---|
| `background` | `#F8FAFC` | Latar dasar layar dan modal penuh |
| `surface` | `#FFFFFF` | Bottom sheet, kartu halte, panel detail |
| `surfaceElevated` | `#FFFFFF` | Pill pencarian melayang, tombol aksi peta |
| `surfaceMuted` | `#EFF4FB` | Latar input pencarian, chip tidak aktif, kotak info |
| `surfacePressed` | `#E2EAF6` | Umpan balik tekan pada item daftar dan tombol netral |
| `textPrimary` | `#0F172A` | Judul, nama halte, nama rute, waktu tempuh |
| `textSecondary` | `#334155` | Subjudul, headsign, keterangan segmen perjalanan |
| `textMuted` | `#475569` | Jarak halte, metadata, label sekunder (kontras >= 6.8:1) |
| `border` | `#CBD5E1` | Garis tepi kartu, input, chip, pemisah tegas |
| `borderSubtle` | `#E2E8F0` | Pemisah antar baris daftar |
| `primary` | `#2563EB` | Aksi utama, tombol cari rute, indikator posisi |
| `onPrimary` | `#FFFFFF` | Teks dan ikon di atas warna `primary` (kontras 5.17:1) |
| `primarySoft` | `#DBEAFE` | Latar highlight status aktif |
| `onPrimarySoft` | `#1E3A8A` | Teks di atas `primarySoft` |
| `accent` | `#C2410C` | CTA penekanan tinggi (kontras putih 5.18:1) |
| `onAccent` | `#FFFFFF` | Teks di atas `accent` |
| `success` | `#15803D` | Status data mutakhir atau mode Live |
| `successSoft` | `#DCFCE7` | Latar badge status sukses |
| `onSuccessSoft` | `#14532D` | Teks di atas `successSoft` |
| `warning` | `#B45309` | Indikator Estimasi Jadwal dan peringatan non-kritis |
| `warningSoft` | `#FEF3C7` | Latar badge `Estimasi Jadwal` dan label `Hanya melintas` |
| `onWarningSoft` | `#78350F` | Teks di atas `warningSoft` |
| `danger` | `#B91C1C` | Error unduhan, gagal verifikasi SHA-256, rute tidak ditemukan |
| `dangerSoft` | `#FEE2E2` | Latar banner error |
| `onDangerSoft` | `#7F1D1D` | Teks di atas `dangerSoft` |

### Tema Gelap (Dark)

| Peran Token | Nilai Hex | Penggunaan |
|---|---|---|
| `background` | `#0B1120` | Latar dasar OLED-friendly |
| `surface` | `#111827` | Bottom sheet dan kartu informasi |
| `surfaceElevated` | `#1E293B` | Pill pencarian, tombol FAB peta, dialog modal |
| `surfaceMuted` | `#1E293B` | Latar input, chip tidak aktif |
| `surfacePressed` | `#293548` | Umpan balik tekan komponen interaktif |
| `textPrimary` | `#F8FAFC` | Teks utama (kontras >= 11.8:1 di seluruh permukaan) |
| `textSecondary` | `#CBD5E1` | Subjudul dan detail sekunder (kontras >= 8.3:1) |
| `textMuted` | `#A3B3C6` | Metadata dan label pendukung (kontras >= 5.7:1 termasuk saat ditekan) |
| `border` | `#334155` | Garis tepi kartu, tombol melayang, input |
| `borderSubtle` | `#1F2937` | Pemisah antar baris daftar |
| `primary` | `#60A5FA` | Aksi utama pada tema gelap |
| `onPrimary` | `#0B1120` | Teks di atas `primary` gelap (kontras >= 7.5:1) |
| `primarySoft` | `#1E3A5F` | Latar highlight terpilih |
| `onPrimarySoft` | `#DBEAFE` | Teks di atas `primarySoft` |
| `accent` | `#FB923C` | CTA penekanan pada tema gelap |
| `onAccent` | `#0B1120` | Teks di atas `accent` gelap |
| `success` | `#4ADE80` | Status data mutakhir atau Live |
| `successSoft` | `#14532D` | Latar badge sukses |
| `onSuccessSoft` | `#DCFCE7` | Teks di atas `successSoft` |
| `warning` | `#FBBF24` | Indikator Estimasi Jadwal |
| `warningSoft` | `#451A03` | Latar badge `Estimasi Jadwal` dan `Hanya melintas` |
| `onWarningSoft` | `#FDE68A` | Teks di atas `warningSoft` |
| `danger` | `#F87171` | Error dan peringatan kritis |
| `dangerSoft` | `#450A0A` | Latar banner error |
| `onDangerSoft` | `#FECACA` | Teks di atas `dangerSoft` |

### Warna Resmi 6 Moda (7 Nilai `TransitMode`) Jabodetabek

| Mode | Warna Utama | Teks di Atasnya | Label UI |
|---|---|---|---|
| `tj_brt` | `#00529B` | `#FFFFFF` | TJ BRT |
| `tj_non_brt` | `#0369A1` | `#FFFFFF` | TJ Non-BRT |
| `mikrotrans` | `#0F766E` | `#FFFFFF` | Mikrotrans |
| `krl` | `#D71920` | `#FFFFFF` | KRL Commuter |
| `mrt` | `#0055A5` | `#FFFFFF` | MRT Jakarta |
| `lrt_jkt` | `#E50012` | `#FFFFFF` | LRT Jakarta |
| `lrt_jbk` | `#0E6938` | `#FFFFFF` | LRT Jabodebek (Lini Bekasi `#0E6938`, Lini Cibubur `#20409A`) |

---

## 3. Tipografi, Spasi, Radius, dan Target Sentuh

### Tipografi
Gunakan font sistem Android (Roboto) agar ukuran APK tetap kecil dan keterbacaan konsisten dengan Dynamic Type. Angka waktu kedatangan, durasi, jarak, dan tarif wajib memakai `fontVariant: ['tabular-nums']` agar angka tidak bergeser saat diperbarui.

- `display`: 24sp / lineHeight 30 / weight 700 (judul layar bootstrap dan ringkasan waktu rute)
- `heading`: 18sp / lineHeight 24 / weight 700 (judul bottom sheet dan modal)
- `title`: 16sp / lineHeight 22 / weight 600 (nama halte, rute utama, CTA)
- `body`: 14sp / lineHeight 20 / weight 400 (teks informasi umum dan atribusi)
- `bodyMedium`: 14sp / lineHeight 20 / weight 500 (label chip dan baris rute)
- `caption`: 12sp / lineHeight 16 / weight 500 (jarak halte, headsign, metadata)
- `micro`: 11sp / lineHeight 14 / weight 600 (badge kode rute dan label status)

### Ritme Spasi 4/8dp
`xs: 4`, `sm: 8`, `md: 12`, `lg: 16`, `xl: 24`, `xxl: 32`, `xxxl: 48`.
Gunakan padding horizontal layar `16dp` (`lg`), jarak antar tombol sentuh minimal `8dp` (`sm`), dan jarak antar bagian konten `16dp` sampai `24dp`.

### Radius Sudut
- `sm`: 8dp (badge kode rute, kotak status kecil)
- `md`: 12dp (kartu halte, kolom input, tombol utama)
- `lg`: 16dp (floating search pill, modal dialog)
- `xl`: 24dp (sudut atas bottom sheet)
- `pill`: 9999dp (chip filter moda, tombol recenter GPS, badge freshness)

### Target Sentuh dan Safe Area
- Seluruh kontrol interaktif Android (tombol ikon, chip filter moda, baris daftar yang dapat diketuk, tombol tutup modal) wajib memiliki luas sentuh minimal `48x48dp` (`minHeight: 48`, `minWidth: 48` atau ditambah `hitSlop`).
- Jarak antar target sentuh yang bersebelahan minimal `8dp`.
- Semua header melayang, tombol samping, dan bottom sheet wajib mematuhi `useSafeAreaInsets()` agar tidak tertutup status bar, poni layar, atau bilah gestur Android.

---

## 4. Pedoman Komponen React Native

### Ikon Vektor (Nol Emoji)
- Dilarang keras memakai emoji sebagai ikon atau ilustrasi.
- Gunakan satu keluarga ikon vektor konsisten dari `@expo/vector-icons` (`MaterialCommunityIcons` untuk ikon moda transportasi, peta, kompas, halte, dan navigasi).
- Ukuran ikon standar: `sm: 16`, `md: 20`, `lg: 24`.
- Ikon dekoratif di samping teks tidak perlu label pembaca layar terpisah; tombol ikon mandiri wajib memiliki `accessibilityRole="button"` dan `accessibilityLabel` dalam Bahasa Indonesia yang jelas.

### Interaksi dan Performa Render
- Gunakan `Pressable` (bukan `TouchableOpacity` untuk komponen baru) dengan umpan balik tekan yang jelas (perubahan warna permukaan atau opacity `0.85` tanpa mengubah ukuran tata letak).
- Gunakan `FlatList` dengan `React.memo` dan callback `useCallback` untuk daftar halte, hasil pencarian, dan hasil perjalanan.
- Pisahkan state animasi kendaraan (tick setiap 1,5 detik) dari state form Trip Planner dan modal agar input pengguna tidak ikut re-render.
- Patuhi zoom-based filtering ketat pada peta: zoom di bawah 12 menampilkan jalur rel dan koridor TJ BRT; zoom 12 sampai 13.9 menambahkan stasiun rel dan halte BRT; zoom 14 ke atas menampilkan rute dan halte Mikrotrans serta Non-BRT dengan clustering.

### Kejujuran Status Data dan Lisensi
- Badge `Estimasi Jadwal` wajib tampil jelas pada panel detail kendaraan, daftar keberangkatan, dan layar info selama sumber data berupa `schedule_estimate`.
- Stop yang berstatus `isPassThroughOnly = true` wajib menampilkan penanda tegas `Hanya melintas` dan tidak disarankan sebagai halte naik.
- Layar Status Data/Info wajib menampilkan tombol `Periksa Pembaruan Data`, versi dataset `transit.sqlite` dan `jabodetabek.pmtiles`, serta atribusi wajib PT Transportasi Jakarta (CC BY 4.0) dan ModaHub by PetakPeta + kontributor OpenStreetMap (ODbL 1.0).

---

## 5. Daftar Anti-Pattern (Wajib Dihindari)

- Menggunakan emoji sebagai pengganti ikon transportasi atau tombol navigasi.
- Memasang warna hex acak langsung di file komponen tanpa token `src/theme/tokens.ts`.
- Membuat tombol atau chip filter dengan tinggi atau lebar sentuh di bawah `48dp`.
- Mengubah skala atau ukuran kotak saat tombol ditekan sehingga menggeser elemen sekitar.
- Menyembunyikan teks status `Estimasi Jadwal` atau melabelinya sebagai `Live`.
- Menggabungkan state pembaruan posisi kendaraan 1,5 detik ke komponen root yang menyebabkan seluruh layar re-render.
- Memakai `ScrollView` + `.map()` untuk daftar panjang hasil pencarian halte.

---

## 6. Checklist Pra-Serah Terima UI

- [ ] Nol emoji di seluruh UI, teks, dan komentar kode.
- [ ] Semua warna, spasi, radius, dan tipografi memakai token dari `src/theme/tokens.ts`.
- [ ] Kontras teks utama, sekunder, dan muted >= 4.5:1 pada tema terang dan gelap.
- [ ] Seluruh kontrol interaktif memiliki target sentuh >= 48x48dp dan jarak antar kontrol >= 8dp.
- [ ] Safe area atas dan bawah dipatuhi pada seluruh layar, floating bar, dan bottom sheet.
- [ ] Badge `Estimasi Jadwal`, tarif dasar, label `Hanya melintas`, dan atribusi CC BY 4.0 / ODbL 1.0 tampil jelas.
- [ ] Pembaruan kendaraan 1,5 detik terisolasi dari re-render komponen UI lain.
