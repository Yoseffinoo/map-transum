import 'dart:async';

import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';

/// Jenis pilihan yang dikembalikan oleh [SearchScreen].
enum SearchSelectionKind {
  place,
  myLocation,
  pickOnMap,
}

/// Hasil pemilihan lokasi dari [SearchScreen] ke pemanggil via `Navigator.pop`.
class SearchSelectionResult {
  const SearchSelectionResult._({
    required this.kind,
    this.place,
  });

  const SearchSelectionResult.place(GeocodingResult result)
      : this._(kind: SearchSelectionKind.place, place: result);

  const SearchSelectionResult.myLocation()
      : this._(kind: SearchSelectionKind.myLocation);

  const SearchSelectionResult.pickOnMap()
      : this._(kind: SearchSelectionKind.pickOnMap);

  final SearchSelectionKind kind;
  final GeocodingResult? place;
}

/// Layar pencarian lokasi penuh yang tahan tertutup keyboard lunak pada Android 15 edge-to-edge.
/// Kolom input selalu berada di paling atas dan [Scaffold] memakai `resizeToAvoidBottomInset: true`.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.onSearch,
    this.title = 'Cari Lokasi',
    this.hintText = 'Cari tempat, alamat, halte, atau stasiun...',
    this.initialQuery = '',
    this.hasUserLocation = false,
    this.allowPickOnMap = true,
  });

  final Future<List<GeocodingResult>> Function(String query) onSearch;
  final String title;
  final String hintText;
  final String initialQuery;
  final bool hasUserLocation;
  final bool allowPickOnMap;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final TextEditingController _controller;
  Timer? _debounceTimer;
  int _requestSerial = 0;
  bool _isLoading = false;
  List<GeocodingResult> _results = const <GeocodingResult>[];
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _controller.addListener(_handleQueryChanged);
    final initial = widget.initialQuery.trim();
    if (initial.length >= 2) {
      unawaited(_executeSearch(initial));
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.removeListener(_handleQueryChanged);
    _controller.dispose();
    super.dispose();
  }

  void _handleQueryChanged() {
    setState(() {});
    final trimmed = _controller.text.trim();
    _debounceTimer?.cancel();

    if (trimmed.length < 2) {
      _requestSerial += 1;
      if (_isLoading || _results.isNotEmpty || _lastQuery != trimmed) {
        setState(() {
          _isLoading = false;
          _results = const <GeocodingResult>[];
          _lastQuery = trimmed;
        });
      }
      return;
    }

    _debounceTimer = Timer(const Duration(milliseconds: 220), () {
      unawaited(_executeSearch(trimmed));
    });
  }

  Future<void> _executeSearch(String query) async {
    final currentSerial = ++_requestSerial;
    if (mounted) {
      setState(() {
        _isLoading = true;
        _lastQuery = query;
      });
    }

    try {
      final fetched = await widget.onSearch(query);
      if (!mounted || currentSerial != _requestSerial) {
        return;
      }
      setState(() {
        _results = fetched;
        _isLoading = false;
      });
    } on Object {
      if (!mounted || currentSerial != _requestSerial) {
        return;
      }
      setState(() {
        _results = const <GeocodingResult>[];
        _isLoading = false;
      });
    }
  }

  void _clearInput() {
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final bottomPadding = MediaQuery.paddingOf(context).bottom + TransumSpacing.lg;
    final hasText = _controller.text.isNotEmpty;
    final trimmed = _controller.text.trim();

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: ext.surface,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                TransumSpacing.xs,
                TransumSpacing.sm,
                TransumSpacing.md,
                TransumSpacing.sm,
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Kembali',
                    icon: const Icon(Icons.arrow_back),
                    constraints: const BoxConstraints(
                      minWidth: TransumTouchTarget.minSize,
                      minHeight: TransumTouchTarget.minSize,
                    ),
                  ),
                  const SizedBox(width: TransumSpacing.xs),
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('search-input-field'),
                      controller: _controller,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (String value) {
                        final q = value.trim();
                        if (q.length >= 2) {
                          _debounceTimer?.cancel();
                          unawaited(_executeSearch(q));
                        }
                      },
                      decoration: InputDecoration(
                        hintText: widget.hintText,
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: hasText
                            ? IconButton(
                                onPressed: _clearInput,
                                tooltip: 'Bersihkan teks pencarian',
                                icon: const Icon(Icons.close),
                                constraints: const BoxConstraints(
                                  minWidth: TransumTouchTarget.minSize,
                                  minHeight: TransumTouchTarget.minSize,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.hasUserLocation || widget.allowPickOnMap)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: TransumSpacing.lg,
                  vertical: TransumSpacing.xs,
                ),
                child: Row(
                  children: <Widget>[
                    if (widget.hasUserLocation) ...<Widget>[
                      _QuickActionChip(
                        icon: Icons.my_location,
                        label: 'Lokasi Saya',
                        onTap: () => Navigator.of(context).pop(
                          const SearchSelectionResult.myLocation(),
                        ),
                      ),
                      const SizedBox(width: TransumSpacing.sm),
                    ],
                    if (widget.allowPickOnMap)
                      _QuickActionChip(
                        icon: Icons.pin_drop_outlined,
                        label: 'Pilih di Peta',
                        onTap: () => Navigator.of(context).pop(
                          const SearchSelectionResult.pickOnMap(),
                        ),
                      ),
                  ],
                ),
              ),
            if (_isLoading)
              const LinearProgressIndicator(minHeight: 2)
            else
              const Divider(height: 1),
            Expanded(
              child: _results.isEmpty
                  ? _buildEmptyState(context, trimmed)
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.only(bottom: bottomPadding),
                      itemCount: _results.length,
                      itemBuilder: (BuildContext context, int index) {
                        final item = _results[index];
                        return _SearchResultTile(
                          key: ValueKey<String>(item.id),
                          item: item,
                          onTap: () => Navigator.of(context).pop(
                            SearchSelectionResult.place(item),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, String trimmed) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    if (_isLoading) {
      return const SizedBox.shrink();
    }

    final message = trimmed.length < 2
        ? 'Ketik minimal 2 huruf untuk mencari halte, stasiun, atau lokasi di Jabodetabek.'
        : 'Tidak ditemukan lokasi yang cocok untuk "$trimmed".';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(TransumSpacing.xl),
      child: Column(
        children: <Widget>[
          Icon(
            trimmed.length < 2 ? Icons.search : Icons.location_off_outlined,
            size: 36,
            color: ext.textMuted,
          ),
          const SizedBox(height: TransumSpacing.sm),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: ext.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: ext.surfaceMuted,
        shape: StadiumBorder(side: BorderSide(color: ext.borderSubtle)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TransumTouchTarget.minSize,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TransumSpacing.md,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: TransumSpacing.xs),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: ext.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({
    super.key,
    required this.item,
    required this.onTap,
  });

  final GeocodingResult item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final IconData leadingIcon;
    final bool isOffline;
    final String badgeText;
    final String sourceLabel;
    switch (item.source) {
      case GeocodingSource.offlineStop:
        leadingIcon = Icons.commute;
        isOffline = true;
        badgeText = 'Offline';
        sourceLabel = 'halte atau stasiun offline';
      case GeocodingSource.photon:
      case GeocodingSource.nominatim:
      case GeocodingSource.reverseGeocode:
        leadingIcon = Icons.place_outlined;
        isOffline = false;
        badgeText = 'Online';
        sourceLabel = 'lokasi online';
    }

    return Semantics(
      button: true,
      label: '${item.name}, ${item.subtitle}, sumber $sourceLabel',
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: TransumTouchTarget.minSize,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: TransumSpacing.lg,
            vertical: TransumSpacing.md,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: ext.borderSubtle),
            ),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                leadingIcon,
                color: isOffline ? theme.colorScheme.primary : ext.textSecondary,
              ),
              const SizedBox(width: TransumSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TransumSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: TransumSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: isOffline ? ext.primarySoft : ext.surfaceMuted,
                  borderRadius: BorderRadius.circular(TransumRadius.sm),
                ),
                child: Text(
                  badgeText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: isOffline ? ext.onPrimarySoft : ext.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
