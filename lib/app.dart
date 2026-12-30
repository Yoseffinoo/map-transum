import 'dart:async';

import 'package:flutter/material.dart';

import 'data/asset_bootstrap.dart';
import 'data/dataset_updater.dart';
import 'data/transit_db.dart';
import 'feed/schedule_estimator.dart';
import 'models/transit_models.dart';
import 'screens/main_map_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/bootstrap_view.dart';

/// Root aplikasi TransumMap Jabodetabek.
/// Tema default adalah Terang (putih bersih) dan dapat diubah manual melalui SettingsSheet.
class TransumMapApp extends StatefulWidget {
  const TransumMapApp({super.key});

  @override
  State<TransumMapApp> createState() => _TransumMapAppState();
}

class _TransumMapAppState extends State<TransumMapApp> {
  final ValueNotifier<int> _settingsNotifier = ValueNotifier<int>(0);
  static const ReleaseSourceConfig _releaseSource = ReleaseSourceConfig();

  ThemeMode _themeMode = ThemeMode.light;
  int _pmtilesRevision = 0;

  BootstrapProgress _bootstrapProgress = const BootstrapProgress(
    stage: BootstrapStage.checking,
    progress: 0,
    message: 'Memeriksa salinan data offline...',
  );
  String? _bootstrapError;

  BootstrapResult? _bootstrapResult;
  BootstrapMarker? _marker;
  SqliteTransitRepository? _repository;
  ScheduleFeedProvider? _feedProvider;
  DatasetUpdateStatus? _datasetStatus;
  UpdateCheckResult? _updateCheck;

  bool _isCheckingUpdate = false;
  bool _isDownloadingSqlite = false;
  bool _isDownloadingPmtiles = false;
  double? _downloadProgress;
  String? _updateMessage;
  String? _updateError;

  bool get _canCheckRemoteUpdate => _releaseSource.isConfigured;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeOfflineAssets());
  }

  @override
  void dispose() {
    _settingsNotifier.dispose();
    final repo = _repository;
    if (repo != null) {
      unawaited(repo.close());
    }
    super.dispose();
  }

  void _notifySettingsChanged() {
    _settingsNotifier.value += 1;
  }

  void _setThemeMode(bool isDark) {
    setState(() {
      _themeMode = isDark ? ThemeMode.dark : ThemeMode.light;
    });
    _notifySettingsChanged();
  }

  Future<void> _initializeOfflineAssets() async {
    setState(() {
      _bootstrapError = null;
      _bootstrapProgress = const BootstrapProgress(
        stage: BootstrapStage.checking,
        progress: 0.05,
        message: 'Memeriksa salinan data offline...',
      );
    });

    try {
      final result = await bootstrapOfflineAssets(
        onProgress: (BootstrapProgress progress) {
          if (mounted) {
            setState(() {
              _bootstrapProgress = progress;
            });
          }
        },
      );

      final repo = await openSqfliteTransitRepository(result.sqlitePath);
      final stopNames = await repo.getStopNamesMap();
      final feed = ScheduleFeedProvider(repo, stopNamesById: stopNames);
      final marker = await readBootstrapMarker();
      final status = await buildDatasetUpdateStatus(
        repo,
        sqlitePath: result.sqlitePath,
        pmtilesUri: result.pmtilesUri,
        protomapsBuild:
            marker?.pmtilesVersion ?? result.manifest.protomapsBuild,
        sqliteSizeBytes: marker?.sqliteSize ?? result.manifest.sqlite.sizeBytes,
        pmtilesSizeBytes:
            marker?.pmtilesSize ?? result.manifest.pmtiles.sizeBytes,
      );

      if (!mounted) {
        await repo.close();
        return;
      }

      setState(() {
        _bootstrapResult = result;
        _marker = marker;
        _repository = repo;
        _feedProvider = feed;
        _datasetStatus = status;
        _bootstrapProgress = const BootstrapProgress(
          stage: BootstrapStage.ready,
          progress: 1,
          message: 'Siap digunakan secara offline.',
        );
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _bootstrapError = error.toString();
      });
    }
  }

  Future<void> _handleCheckUpdate() async {
    final currentStatus = _datasetStatus;
    if (!_canCheckRemoteUpdate || currentStatus == null) {
      return;
    }

    setState(() {
      _isCheckingUpdate = true;
      _updateError = null;
      _updateMessage = null;
    });
    _notifySettingsChanged();

    try {
      final check = await checkForDatasetUpdate(
        source: _releaseSource,
        currentVersion: currentStatus.datasetVersion,
        currentSqliteSha256: _marker?.sqliteSha256,
        currentPmtilesSha256: _marker?.pmtilesSha256,
        currentPmtilesVersion: currentStatus.protomapsBuild,
      );
      if (!mounted) {
        return;
      }
      final nextStatus = DatasetUpdateStatus(
        readiness: DatasetReadiness.ready,
        datasetVersion: currentStatus.datasetVersion,
        sqlitePath: currentStatus.sqlitePath,
        pmtilesUri: currentStatus.pmtilesUri,
        latestVersion: check.latestVersion,
        hasUpdate: check.hasUpdate,
        sqliteNeedsUpdate: check.sqliteNeedsUpdate,
        pmtilesNeedsUpdate: check.pmtilesNeedsUpdate,
        builtAtUtc: currentStatus.builtAtUtc,
        protomapsBuild: currentStatus.protomapsBuild,
        sqliteSizeBytes: currentStatus.sqliteSizeBytes,
        pmtilesSizeBytes: currentStatus.pmtilesSizeBytes,
        freshness: currentStatus.freshness,
        attributions: currentStatus.attributions,
        overridesApplied: currentStatus.overridesApplied,
        countsByMode: currentStatus.countsByMode,
        lastCheckedAtMs: check.checkedAtMs,
      );
      setState(() {
        _updateCheck = check;
        _datasetStatus = nextStatus;
        _updateMessage = check.hasUpdate
            ? 'Tersedia pembaruan dataset versi ${check.latestVersion}.'
            : 'Dataset Anda sudah versi terbaru (${check.latestVersion}).';
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _updateError =
            'Gagal memeriksa pembaruan data: ${error.toString()}';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingUpdate = false;
        });
        _notifySettingsChanged();
      }
    }
  }

  Future<void> _handleDownloadSqlite() async {
    final check = _updateCheck;
    final status = _datasetStatus;
    final bootstrap = _bootstrapResult;
    if (!_canCheckRemoteUpdate ||
        check == null ||
        status == null ||
        bootstrap == null) {
      return;
    }

    setState(() {
      _isDownloadingSqlite = true;
      _downloadProgress = 0;
      _updateError = null;
      _updateMessage = null;
    });
    _notifySettingsChanged();

    var closedForSwap = false;
    try {
      final oldRepo = _repository;
      await applySqliteUpdate(
        source: _releaseSource,
        manifest: check.manifest,
        activeSqlitePath: bootstrap.sqlitePath,
        onProgress: (DownloadProgressInfo progress) {
          if (mounted) {
            setState(() {
              _downloadProgress = progress.ratio;
            });
            _notifySettingsChanged();
          }
        },
        onBeforeSwap: () async {
          closedForSwap = true;
          await oldRepo?.close();
        },
        onAfterSwap: (String sqlitePath) async {
          final reopened = await openSqfliteTransitRepository(sqlitePath);
          closedForSwap = false;
          final stopNames = await reopened.getStopNamesMap();
          final nextFeed = ScheduleFeedProvider(
            reopened,
            stopNamesById: stopNames,
          );
          final nextMarker = await readBootstrapMarker();
          final builtStatus = await buildDatasetUpdateStatus(
            reopened,
            sqlitePath: sqlitePath,
            pmtilesUri: bootstrap.pmtilesUri,
            protomapsBuild: nextMarker?.pmtilesVersion ?? status.protomapsBuild,
            sqliteSizeBytes: nextMarker?.sqliteSize ?? check.manifest.sqlite.sizeBytes,
            pmtilesSizeBytes: nextMarker?.pmtilesSize ?? status.pmtilesSizeBytes,
            lastCheckedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          final mergedStatus = DatasetUpdateStatus(
            readiness: DatasetReadiness.ready,
            datasetVersion: builtStatus.datasetVersion,
            sqlitePath: builtStatus.sqlitePath,
            pmtilesUri: builtStatus.pmtilesUri,
            latestVersion: check.latestVersion,
            hasUpdate: check.pmtilesNeedsUpdate,
            sqliteNeedsUpdate: false,
            pmtilesNeedsUpdate: check.pmtilesNeedsUpdate,
            builtAtUtc: builtStatus.builtAtUtc,
            protomapsBuild: builtStatus.protomapsBuild,
            sqliteSizeBytes: builtStatus.sqliteSizeBytes,
            pmtilesSizeBytes: builtStatus.pmtilesSizeBytes,
            freshness: nextFeed.freshness,
            attributions: builtStatus.attributions,
            overridesApplied: builtStatus.overridesApplied,
            countsByMode: builtStatus.countsByMode,
            lastCheckedAtMs: builtStatus.lastCheckedAtMs,
          );
          if (!mounted) {
            await reopened.close();
            return;
          }
          setState(() {
            _repository = reopened;
            _feedProvider = nextFeed;
            _marker = nextMarker;
            _datasetStatus = mergedStatus;
            _updateCheck = UpdateCheckResult(
              hasUpdate: check.pmtilesNeedsUpdate,
              currentVersion: check.latestVersion,
              latestVersion: check.latestVersion,
              manifest: check.manifest,
              sqliteNeedsUpdate: false,
              pmtilesNeedsUpdate: check.pmtilesNeedsUpdate,
              checkedAtMs: check.checkedAtMs,
            );
            _updateMessage =
                'Jadwal berhasil diperbarui ke versi ${check.latestVersion}.';
          });
        },
      );
    } on Object catch (error) {
      if (closedForSwap) {
        try {
          final recovered =
              await openSqfliteTransitRepository(bootstrap.sqlitePath);
          final stopNames = await recovered.getStopNamesMap();
          if (mounted) {
            setState(() {
              _repository = recovered;
              _feedProvider = ScheduleFeedProvider(
                recovered,
                stopNamesById: stopNames,
              );
            });
          } else {
            await recovered.close();
          }
        } on Object {
          // Biarkan pesan error utama tetap diteruskan ke pengguna.
        }
      }
      if (mounted) {
        setState(() {
          _updateError = 'Gagal memperbarui jadwal SQLite: ${error.toString()}';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloadingSqlite = false;
          _downloadProgress = null;
        });
        _notifySettingsChanged();
      }
    }
  }

  Future<void> _handleDownloadPmtiles() async {
    final check = _updateCheck;
    final status = _datasetStatus;
    final bootstrap = _bootstrapResult;
    if (!_canCheckRemoteUpdate ||
        check == null ||
        status == null ||
        bootstrap == null) {
      return;
    }

    setState(() {
      _isDownloadingPmtiles = true;
      _downloadProgress = 0;
      _updateError = null;
      _updateMessage = null;
    });
    _notifySettingsChanged();

    try {
      await applyPmtilesUpdate(
        source: _releaseSource,
        manifest: check.manifest,
        activePmtilesPath: bootstrap.pmtilesPath,
        onProgress: (DownloadProgressInfo progress) {
          if (mounted) {
            setState(() {
              _downloadProgress = progress.ratio;
            });
            _notifySettingsChanged();
          }
        },
      );
      final nextMarker = await readBootstrapMarker();
      if (!mounted) {
        return;
      }
      setState(() {
        _pmtilesRevision += 1;
        _marker = nextMarker;
        _updateCheck = UpdateCheckResult(
          hasUpdate: check.sqliteNeedsUpdate,
          currentVersion: check.currentVersion,
          latestVersion: check.latestVersion,
          manifest: check.manifest,
          sqliteNeedsUpdate: check.sqliteNeedsUpdate,
          pmtilesNeedsUpdate: false,
          checkedAtMs: check.checkedAtMs,
        );
        _datasetStatus = DatasetUpdateStatus(
          readiness: DatasetReadiness.ready,
          datasetVersion: status.datasetVersion,
          sqlitePath: status.sqlitePath,
          pmtilesUri: status.pmtilesUri,
          latestVersion: status.latestVersion,
          hasUpdate: check.sqliteNeedsUpdate,
          sqliteNeedsUpdate: check.sqliteNeedsUpdate,
          pmtilesNeedsUpdate: false,
          builtAtUtc: status.builtAtUtc,
          protomapsBuild: nextMarker?.pmtilesVersion ?? check.manifest.protomapsBuild,
          sqliteSizeBytes: status.sqliteSizeBytes,
          pmtilesSizeBytes: nextMarker?.pmtilesSize ?? check.manifest.pmtiles.sizeBytes,
          freshness: status.freshness,
          attributions: status.attributions,
          overridesApplied: status.overridesApplied,
          countsByMode: status.countsByMode,
          lastCheckedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        _updateMessage = 'Peta dasar offline berhasil diperbarui.';
      });
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _updateError =
              'Gagal memperbarui peta dasar PMTiles: ${error.toString()}';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isDownloadingPmtiles = false;
          _downloadProgress = null;
        });
        _notifySettingsChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = _repository;
    final feed = _feedProvider;
    final bootstrap = _bootstrapResult;
    final status = _datasetStatus;

    return MaterialApp(
      title: 'TransumMap Jabodetabek',
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: _themeMode,
      home: repo != null &&
              feed != null &&
              bootstrap != null &&
              status != null
          ? MainMapScreen(
              repository: repo,
              feedProvider: feed,
              pmtilesUri: bootstrap.pmtilesUri,
              pmtilesRevision: _pmtilesRevision,
              datasetStatus: status,
              isDarkMode: _themeMode == ThemeMode.dark,
              onThemeChanged: _setThemeMode,
              canCheckRemoteUpdate: _canCheckRemoteUpdate,
              isCheckingUpdate: _isCheckingUpdate,
              isDownloadingSqlite: _isDownloadingSqlite,
              isDownloadingPmtiles: _isDownloadingPmtiles,
              downloadProgress: _downloadProgress,
              updateMessage: _updateMessage,
              updateError: _updateError,
              onCheckUpdate: () => unawaited(_handleCheckUpdate()),
              onDownloadSqlite: () => unawaited(_handleDownloadSqlite()),
              onDownloadPmtiles: () => unawaited(_handleDownloadPmtiles()),
              settingsStateListenable: _settingsNotifier,
            )
          : BootstrapView(
              progress: _bootstrapProgress,
              errorMessage: _bootstrapError,
              onRetry: () => unawaited(_initializeOfflineAssets()),
            ),
    );
  }
}
