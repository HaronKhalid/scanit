import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/theme/scanit_tokens.dart';
import '../../core/widgets/scanit_ui.dart';
import '../library/document_actions_sheet.dart';
import '../library/library_controller.dart';
import '../library/library_ui.dart';
import '../reader/pdf_search_service.dart';
import 'recent_searches.dart';

enum _DateFilter {
  any('Any date'),
  week('Last 7 days'),
  month('Last 30 days'),
  year('This year');

  const _DateFilter(this.label);
  final String label;
}

enum _TypeFilter {
  any('Any type'),
  pdf('PDF'),
  image('Images'),
  office('Docs');

  const _TypeFilter(this.label);
  final String label;
}

/// A search hit: either the title matched or the OCR text did (with snippet).
@immutable
class SearchHit {
  const SearchHit({
    required this.document,
    required this.titleMatch,
    this.snippetBefore = '',
    this.snippetMatch = '',
    this.snippetAfter = '',
  });

  final ScanDocument document;
  final bool titleMatch;
  final String snippetBefore;
  final String snippetMatch;
  final String snippetAfter;
}

/// Finds [query] in titles and OCR text caches (EN/UR normalised).
List<SearchHit> searchDocuments(List<ScanDocument> docs, String query) {
  final q = normalizeForSearch(query).trim();
  if (q.isEmpty) return const [];
  final titleHits = <SearchHit>[];
  final textHits = <SearchHit>[];
  for (final d in docs) {
    if (normalizeForSearch(d.title).contains(q)) {
      titleHits.add(SearchHit(document: d, titleMatch: true));
      continue;
    }
    final text = d.ocrTextCache;
    if (text.isEmpty || !normalizeForSearch(text).contains(q)) continue;
    // Best-effort snippet on the raw text (case-insensitive).
    final lower = text.toLowerCase();
    final idx = lower.indexOf(query.trim().toLowerCase());
    if (idx < 0) {
      textHits.add(SearchHit(document: d, titleMatch: false));
      continue;
    }
    final end = idx + query.trim().length;
    final start = (idx - 28).clamp(0, text.length);
    final stop = (end + 40).clamp(0, text.length);
    String clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ');
    textHits.add(
      SearchHit(
        document: d,
        titleMatch: false,
        snippetBefore: clean(text.substring(start, idx)),
        snippetMatch: text.substring(idx, end),
        snippetAfter: clean(text.substring(end, stop)),
      ),
    );
  }
  return [...titleHits, ...textHits];
}

/// Search (design: Search): titles + text inside scans, recent searches
/// persisted locally, Date / Type / Folder filters.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialQuery,
  );
  late String _query = widget.initialQuery;
  _DateFilter _date = _DateFilter.any;
  _TypeFilter _type = _TypeFilter.any;
  String? _folderId;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _commit() {
    unawaited(ref.read(recentSearchesProvider.notifier).add(_query));
  }

  bool _passes(ScanDocument d) {
    final now = DateTime.now();
    final okDate = switch (_date) {
      _DateFilter.any => true,
      _DateFilter.week => now.difference(d.updatedAt).inDays < 7,
      _DateFilter.month => now.difference(d.updatedAt).inDays < 30,
      _DateFilter.year => d.updatedAt.year == now.year,
    };
    final kind = docKindOf(d);
    final okType = switch (_type) {
      _TypeFilter.any => true,
      _TypeFilter.pdf => kind == DocKind.pdf,
      _TypeFilter.image => kind == DocKind.image,
      _TypeFilter.office => kind == DocKind.office,
    };
    final okFolder = _folderId == null || d.folderId == _folderId;
    return okDate && okType && okFolder;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.scanItTokens;
    final lib = ref.watch(libraryControllerProvider).asData?.value;
    final recent = ref.watch(recentSearchesProvider);
    final docs = (lib?.allDocuments ?? const <ScanDocument>[])
        .where(_passes)
        .toList(growable: false);
    final hits = searchDocuments(docs, _query);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final folders = lib?.folders ?? const <Folder>[];
    final folderName = lib?.folderById(_folderId)?.name;

    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Row(
              children: [
                HeaderIconButton(
                  iconPath: rtl ? AppIcons.chevronRight : AppIcons.chevronLeft,
                  tooltip: 'Back',
                  onPressed: () => context.pop(),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    height: 48,
                    padding: const EdgeInsetsDirectional.only(start: 14),
                    decoration: BoxDecoration(
                      color: tokens.bgSurface,
                      borderRadius: BorderRadius.circular(
                        ScanItTokens.radiusButton,
                      ),
                      border: Border.all(color: tokens.brandPrimary, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.brandPrimaryContainer,
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        StrokeIcon(
                          ScanItIcons.search,
                          size: 20,
                          color: tokens.brandPrimary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            key: const Key('search-field'),
                            controller: _controller,
                            autofocus: widget.initialQuery.isEmpty,
                            textInputAction: TextInputAction.search,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                            decoration: const InputDecoration(
                              hintText: 'Search documents and text',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                            ),
                            onChanged: (v) => setState(() => _query = v),
                            onSubmitted: (_) => _commit(),
                          ),
                        ),
                        if (_query.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _controller.clear();
                              setState(() => _query = '');
                            },
                            icon: StrokeIcon(
                              AppIcons.close,
                              size: 18,
                              strokeWidth: 2,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (recent.isNotEmpty) ...[
              const SizedBox(height: 20),
              SectionLabel(
                'Recent searches',
                trailing: TextButton(
                  onPressed: () => unawaited(
                    ref.read(recentSearchesProvider.notifier).clear(),
                  ),
                  child: const Text('Clear'),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: recent.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => PillChip(
                    label: recent[i],
                    selected: false,
                    leadingIcon: AppIcons.clock,
                    onTap: () {
                      _controller.text = recent[i];
                      setState(() => _query = recent[i]);
                      _commit();
                    },
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _FilterMenu<_DateFilter>(
                  label: _date == _DateFilter.any ? 'Date' : _date.label,
                  active: _date != _DateFilter.any,
                  values: _DateFilter.values,
                  labelOf: (v) => v.label,
                  onSelected: (v) => setState(() => _date = v),
                ),
                _FilterMenu<_TypeFilter>(
                  label: _type == _TypeFilter.any ? 'Type' : _type.label,
                  active: _type != _TypeFilter.any,
                  values: _TypeFilter.values,
                  labelOf: (v) => v.label,
                  onSelected: (v) => setState(() => _type = v),
                ),
                _FilterMenu<String>(
                  label: folderName ?? 'Folder',
                  active: _folderId != null,
                  values: ['', ...folders.map((f) => f.id)],
                  labelOf: (id) => id.isEmpty
                      ? 'Any folder'
                      : folders.firstWhere((f) => f.id == id).name,
                  onSelected: (id) =>
                      setState(() => _folderId = id.isEmpty ? null : id),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (_query.trim().isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Search names and the text inside your scans. '
                  'Everything is searched on this device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tokens.textSecondary),
                ),
              )
            else ...[
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: hits.length == 1
                          ? '1 result'
                          : '${hits.length} results',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    TextSpan(
                      text: ' for “${_query.trim()}” · names and page text',
                    ),
                  ],
                ),
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
              const SizedBox(height: 10),
              for (final hit in hits) ...[
                _hitTile(context, hit, lib),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _hitTile(BuildContext context, SearchHit hit, LibraryState? lib) {
    final tokens = context.scanItTokens;
    final doc = hit.document;
    final folder = lib?.folderById(doc.folderId);
    final markStyle = TextStyle(
      backgroundColor: tokens.brandSecondaryContainer,
      color: tokens.onBrandSecondaryContainer,
      fontWeight: FontWeight.w600,
    );
    Widget title;
    if (hit.titleMatch) {
      title = _highlighted(doc.title, _query.trim(), tokens, markStyle);
    } else {
      title = Text(
        doc.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
        ),
      );
    }
    final meta = [
      ?folder?.name,
      friendlyDate(doc.updatedAt, withTime: false),
      pagesLabel(doc.pageCount),
    ].join(' · ');
    return DocumentRowCard(
      key: ValueKey('search-hit-${doc.id}'),
      document: doc,
      titleWidget: title,
      meta: hit.titleMatch ? meta : 'Found in page text · $meta',
      showBadge: hit.titleMatch,
      extra: hit.titleMatch || hit.snippetMatch.isEmpty
          ? null
          : Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.bgCanvas,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '“…${hit.snippetBefore}'),
                    TextSpan(text: hit.snippetMatch, style: markStyle),
                    TextSpan(text: '${hit.snippetAfter}…”'),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ),
      onTap: () {
        _commit();
        unawaited(openAndRefresh(context, ref, doc));
      },
      onMore: () => unawaited(showDocumentActionsSheet(context, ref, doc)),
    );
  }

  Widget _highlighted(
    String text,
    String query,
    ScanItTokens tokens,
    TextStyle markStyle,
  ) {
    final lower = text.toLowerCase();
    final idx = query.isEmpty ? -1 : lower.indexOf(query.toLowerCase());
    final base = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: tokens.textPrimary,
    );
    if (idx < 0) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: base,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + query.length),
            style: markStyle,
          ),
          TextSpan(text: text.substring(idx + query.length)),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: base,
    );
  }
}

class _FilterMenu<T> extends StatelessWidget {
  const _FilterMenu({
    required this.label,
    required this.active,
    required this.values,
    required this.labelOf,
    required this.onSelected,
  });

  final String label;
  final bool active;
  final List<T> values;
  final String Function(T) labelOf;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) => PillChip(
        label: label,
        selected: active,
        accent: true,
        radius: 10,
        trailingIcon: AppIcons.chevronDown,
        onTap: () async {
          final box = context.findRenderObject()! as RenderBox;
          final overlay =
              Overlay.of(context).context.findRenderObject()! as RenderBox;
          final position = RelativeRect.fromRect(
            Rect.fromPoints(
              box.localToGlobal(Offset(0, box.size.height), ancestor: overlay),
              box.localToGlobal(
                box.size.bottomRight(Offset.zero),
                ancestor: overlay,
              ),
            ),
            Offset.zero & overlay.size,
          );
          final picked = await showMenu<T>(
            context: context,
            position: position,
            items: [
              for (final v in values)
                PopupMenuItem<T>(value: v, child: Text(labelOf(v))),
            ],
          );
          if (picked != null) onSelected(picked);
        },
      ),
    );
  }
}
