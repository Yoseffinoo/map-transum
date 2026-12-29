import '../models/transit_models.dart';

/// Memformat durasi dalam detik menjadi string ringkas Bahasa Indonesia.
/// Contoh: `4500` -> `1 j 15 mnt`, `720` -> `12 mnt`.
String formatDurationSec(int seconds) {
  if (seconds <= 0) {
    return '< 1 mnt';
  }
  final totalMinutes = (seconds / 60).round();
  final safeMinutes = totalMinutes < 1 ? 1 : totalMinutes;
  if (safeMinutes < 60) {
    return '$safeMinutes mnt';
  }
  final hours = safeMinutes ~/ 60;
  final minutes = safeMinutes % 60;
  if (minutes == 0) {
    return '$hours j';
  }
  return '$hours j $minutes mnt';
}

/// Memformat jarak dalam meter menjadi satuan meter atau kilometer.
/// Contoh: `65` -> `65 m`, `1400` -> `1,4 km`.
String formatDistance(double meters) {
  if (!meters.isFinite || meters <= 0) {
    return '0 m';
  }
  if (meters < 50) {
    return '< 50 m';
  }
  if (meters < 1000) {
    return '${meters.round()} m';
  }
  final km = (meters / 1000).toStringAsFixed(1).replaceAll('.', ',');
  return '$km km';
}

/// Memformat nominal rupiah dengan pemisah ribuan titik.
/// Contoh: `3500` -> `Rp 3.500`, `0` -> `Gratis`.
String formatIdr(int amount) {
  if (amount <= 0) {
    return 'Gratis';
  }
  final digits = amount.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final posFromRight = digits.length - i;
    if (i > 0 && posFromRight % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  return 'Rp $buffer';
}

/// Memformat waktu GTFS (detik sejak tengah malam) ke format `HH.mm WIB` atau `HH.mm`.
String formatGtfsClock(int secondsSinceMidnight, {bool withZone = true}) {
  final safeSec = secondsSinceMidnight < 0 ? 0 : secondsSinceMidnight;
  final normalized = safeSec % 86400;
  final hours = normalized ~/ 3600;
  final minutes = (normalized % 3600) ~/ 60;
  final hh = hours.toString().padLeft(2, '0');
  final mm = minutes.toString().padLeft(2, '0');
  return withZone ? '$hh.$mm WIB' : '$hh.$mm';
}

/// Memformat hitung mundur keberangkatan armada.
/// Contoh: `0` -> `Berangkat`, `180` -> `3 mnt`.
String formatCountdownSec(int countdownSec) {
  if (countdownSec <= 30) {
    return 'Berangkat';
  }
  final minutes = (countdownSec / 60).ceil();
  if (minutes < 60) {
    return '$minutes mnt';
  }
  final hours = minutes ~/ 60;
  final remMinutes = minutes % 60;
  if (remMinutes == 0) {
    return '$hours j';
  }
  return '$hours j $remMinutes mnt';
}

/// Memformat headway frekuensi layanan dalam detik menjadi menit.
String formatHeadwaySec(int headwaySec) {
  final minutes = (headwaySec / 60).round();
  final safeMinutes = minutes < 1 ? 1 : minutes;
  return 'Tiap $safeMinutes mnt';
}

/// Memformat epoch milidetik ke waktu Asia/Jakarta (UTC+7 tetap tanpa DST).
String formatWibTime(int epochMs) {
  if (epochMs <= 0) {
    return '-';
  }
  final jakartaDate = DateTime.fromMillisecondsSinceEpoch(
    epochMs + 7 * 3600 * 1000,
    isUtc: true,
  );
  final hh = jakartaDate.hour.toString().padLeft(2, '0');
  final mm = jakartaDate.minute.toString().padLeft(2, '0');
  final ss = jakartaDate.second.toString().padLeft(2, '0');
  return '$hh.$mm.$ss WIB';
}

const List<String> _monthNamesShort = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'Mei',
  'Jun',
  'Jul',
  'Agu',
  'Sep',
  'Okt',
  'Nov',
  'Des',
];

/// Memformat tanggal ISO-8601 UTC menjadi tanggal ringkas WIB.
String formatBuiltDateWib(String? isoUtc) {
  if (isoUtc == null || isoUtc.trim().isEmpty) {
    return 'Tidak diketahui';
  }
  final parsed = DateTime.tryParse(isoUtc.trim());
  if (parsed == null) {
    return isoUtc;
  }
  final wib = parsed.toUtc().add(const Duration(hours: 7));
  final month = _monthNamesShort[wib.month - 1];
  final hh = wib.hour.toString().padLeft(2, '0');
  final mm = wib.minute.toString().padLeft(2, '0');
  return '${wib.day} $month ${wib.year}, $hh.$mm WIB';
}

/// Memformat ukuran byte ke KB atau MB.
String formatBytes(int bytes) {
  if (bytes <= 0) {
    return '0 B';
  }
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) {
    return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
  }
  final kb = (bytes / 1024).round();
  return '$kb KB';
}

const List<String> _compassLabels = <String>[
  'Utara',
  'Timur Laut',
  'Timur',
  'Tenggara',
  'Selatan',
  'Barat Daya',
  'Barat',
  'Barat Laut',
];

/// Mengonversi sudut arah kompas (derajat 0..360) menjadi teks Bahasa Indonesia.
String formatCompassDirection(double bearingDeg) {
  if (!bearingDeg.isFinite) {
    return 'Utara';
  }
  final normalized = ((bearingDeg % 360) + 360) % 360;
  final index = (normalized / 45).round() % 8;
  return _compassLabels[index];
}

/// Menghitung waktu detik sejak tengah malam di zona WIB (UTC+7) dari epoch ms.
int epochMsToWibSecondsOfDay(int epochMs) {
  final wib = DateTime.fromMillisecondsSinceEpoch(
    epochMs + 7 * 3600 * 1000,
    isUtc: true,
  );
  return wib.hour * 3600 + wib.minute * 60 + wib.second;
}

/// Memformat ringkasan jumlah rute dan halte untuk satu moda.
String formatModeSummary(ModeCountSummary summary) =>
    '${summary.routes} rute, ${summary.boardingStops} halte';
