import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/soundboard/myinstants_client.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/theme/app_colors.dart';

const _red = Color(0xFFFF5252);

/// Search myinstants.com from the soundboard: preview a sound on your
/// speakers, add it to the board, or save its file. Nothing goes online
/// until the user types a search or asks for what's trending.
///
/// Sound files are downloaded into [downloadDir] when the user previews or
/// adds one, reused for both, and deleted when this widget goes away (so
/// [onAdd] must copy the file it gets, never move it).
class MyInstantsBrowser extends StatefulWidget {
  const MyInstantsBrowser({
    super.key,
    required this.downloadDir,
    required this.onPreview,
    required this.onStopPreview,
    required this.onAdd,
    this.onSave,
    this.isAdded,
    this.previewPlaying,
    this.client,
    this.onOpenInBrowser,
  });

  /// Where downloaded sounds go (owned by the soundboard).
  final Directory downloadDir;

  /// Plays [file] on the speakers only.
  final Future<void> Function(File file, MyInstant item) onPreview;
  final Future<void> Function() onStopPreview;

  /// Adds [file] to the board: null when added, else the error to show.
  final Future<String?> Function(File file, MyInstant item) onAdd;

  /// Saves a copy of [file] where the user picks (a "Save" button per
  /// result): null when saved or cancelled, else the error to show.
  final Future<String?> Function(File file, MyInstant item)? onSave;

  /// Whether [item] is already on the board ("Added" instead of Add).
  final bool Function(MyInstant item)? isAdded;

  /// Whether a preview is playing, so Stop turns back into Preview when it
  /// ends.
  final ValueListenable<bool>? previewPlaying;

  /// Tests pass one with a fake transport.
  final MyInstantsClient? client;

  /// Defaults to the default browser.
  final void Function(Uri url)? onOpenInBrowser;

  @override
  State<MyInstantsBrowser> createState() => _MyInstantsBrowserState();
}

enum _Source { search, trending }

typedef _Request = ({int seq, _Source source, String query, int page});

class _MyInstantsBrowserState extends State<MyInstantsBrowser> {
  static const _debounceTime = Duration(milliseconds: 450);
  static const _listHeight = 360.0;

  MyInstantsClient? _ownClient;
  MyInstantsClient get _client =>
      widget.client ?? (_ownClient ??= MyInstantsClient());
  final _query = TextEditingController();
  Timer? _debounce;

  // Listing. A newer request cancels the one on its way, and a result for
  // anything but the latest request ([_seq]) is dropped.
  int _seq = 0;
  MyInstantsCancel? _listingCancel;
  _Source? _source;
  String _shownQuery = '';
  List<MyInstant> _items = const [];
  int _page = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  Uri? _errorUrl; // offered in "Open in browser"

  // Sounds.
  final _files = <Uri, File>{}; // downloaded this session
  final _created = <File>{}; // deleted on dispose
  final _busy = <Uri>{}; // downloading or adding
  final _added = <Uri>{};
  Uri? _previewing;
  int _previewToken = 0;

  /// The preview being started (downloaded, decoded): until it plays, the
  /// end of an earlier one doesn't reset its Stop button.
  int? _startingPreview;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    widget.previewPlaying?.addListener(_onPreviewPlaying);
  }

  @override
  void didUpdateWidget(MyInstantsBrowser old) {
    super.didUpdateWidget(old);
    if (old.previewPlaying != widget.previewPlaying) {
      old.previewPlaying?.removeListener(_onPreviewPlaying);
      widget.previewPlaying?.addListener(_onPreviewPlaying);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _listingCancel?.cancel();
    _query.dispose();
    widget.previewPlaying?.removeListener(_onPreviewPlaying);
    _created.forEach(_deleteQuietly);
    _ownClient?.close();
    super.dispose();
  }

  static void _deleteQuietly(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // The soundboard clears its download folder at its next start.
    }
  }

  void _onPreviewPlaying() {
    if (widget.previewPlaying?.value == false &&
        _previewing != null &&
        _startingPreview == null) {
      setState(() => _previewing = null);
    }
  }

  // --- Listing -------------------------------------------------------------

  void _onQueryChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      if (_source == _Source.search) {
        _seq++; // drop a search still on its way
        _listingCancel?.cancel();
        setState(() {
          _source = null;
          _items = const [];
          _hasMore = false;
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
      }
      return;
    }
    _debounce = Timer(_debounceTime, () => _load(_Source.search, q));
  }

  void _searchNow(String text) {
    final q = text.trim();
    if (q.length < 2) return;
    _debounce?.cancel();
    if (_source == _Source.search && _shownQuery == q && !_loading) return;
    _load(_Source.search, q);
  }

  void _trending() {
    _debounce?.cancel();
    _load(_Source.trending, '');
  }

  void _loadMore() => _load(_source!, _shownQuery, page: _page + 1);

  Uri _uriOf(_Source source, String query, int page) => switch (source) {
    _Source.search => MyInstantsClient.searchUri(query, page: page),
    _Source.trending => MyInstantsClient.trendingUri(page: page),
  };

  void _load(_Source source, String query, {int page = 1}) {
    final seq = ++_seq;
    setState(() {
      if (page == 1) {
        _source = source;
        _shownQuery = query;
        _items = const [];
        _hasMore = false;
        _loading = true;
        _loadingMore = false;
      } else {
        _loadingMore = true;
      }
      _error = null;
      _errorUrl = null;
    });
    _listingCancel?.cancel(); // (a stuck request doesn't hold this one up)
    final cancel = _listingCancel = MyInstantsCancel();
    unawaited(
      _fetch((seq: seq, source: source, query: query, page: page), cancel),
    );
  }

  Future<void> _fetch(_Request r, MyInstantsCancel cancel) async {
    MyInstantsPage? result;
    String? error;
    try {
      result = switch (r.source) {
        _Source.search => await _client.search(
          r.query,
          page: r.page,
          cancel: cancel,
        ),
        _Source.trending => await _client.trending(
          page: r.page,
          cancel: cancel,
        ),
      };
    } on MyInstantsException catch (e) {
      if (e.kind == MyInstantsError.cancelled) return;
      error = e.message;
    } catch (_) {
      error = "Couldn't load sounds from myinstants.com.";
    }
    if (!mounted || r.seq != _seq) return;
    setState(() {
      _loading = false;
      _loadingMore = false;
      if (result != null) {
        final more = r.page > 1;
        final seen = {
          if (more)
            for (final i in _items) i.soundUrl,
        };
        _items = [
          if (more) ..._items,
          ...result.items.where((i) => seen.add(i.soundUrl)),
        ];
        _page = r.page;
        _hasMore = result.hasMore;
      } else {
        _error = error;
        _errorUrl = _uriOf(r.source, r.query, r.page);
      }
    });
  }

  void _open(Uri url) {
    final open = widget.onOpenInBrowser;
    if (open != null) {
      open(url);
    } else {
      unawaited(openUrl(url.toString()));
    }
  }

  // --- Sounds --------------------------------------------------------------

  /// The board's answer when there is one (so a sound removed from the
  /// board can be added again), else what was added here.
  bool _isAdded(MyInstant it) =>
      widget.isAdded?.call(it) ?? _added.contains(it.soundUrl);

  /// [it]'s sound file, downloaded on first use. Null when the widget went
  /// away meanwhile.
  Future<File?> _fileFor(MyInstant it) async {
    final url = it.soundUrl;
    final have = _files[url];
    if (have != null && have.existsSync()) return have;
    setState(() => _busy.add(url));
    try {
      final f = await _client.download(it, widget.downloadDir);
      if (!mounted) {
        _deleteQuietly(f);
        return null;
      }
      _files[url] = f;
      _created.add(f);
      return f;
    } finally {
      if (mounted) setState(() => _busy.remove(url));
    }
  }

  Future<void> _preview(MyInstant it) async {
    if (_previewing == it.soundUrl) {
      // Stop (also while it is still loading: it then doesn't start).
      _previewToken++;
      _startingPreview = null;
      setState(() => _previewing = null);
      await widget.onStopPreview();
      return;
    }
    final token = ++_previewToken;
    _startingPreview = token;
    // Stop shows at once, while it downloads and decodes.
    setState(() {
      _actionError = null;
      _previewing = it.soundUrl;
    });
    try {
      final f = await _fileFor(it);
      if (f == null || !mounted || token != _previewToken) return;
      await widget.onPreview(f, it);
    } on MyInstantsException catch (e) {
      if (token == _previewToken) _fail(e.message);
    } catch (_) {
      if (token == _previewToken) _fail("Couldn't play \"${it.title}\".");
    } finally {
      if (_startingPreview == token) _startingPreview = null;
    }
  }

  /// Saves [it]'s sound file where the user picks.
  Future<void> _save(MyInstant it) async {
    final save = widget.onSave;
    if (save == null) return;
    final url = it.soundUrl;
    setState(() => _actionError = null);
    try {
      final f = await _fileFor(it);
      if (f == null || !mounted) return;
      setState(() => _busy.add(url));
      final error = await save(f, it);
      if (mounted && error != null) setState(() => _actionError = error);
    } on MyInstantsException catch (e) {
      _fail(e.message, keepPreview: true);
    } catch (_) {
      _fail("Couldn't save \"${it.title}\".", keepPreview: true);
    } finally {
      if (mounted) setState(() => _busy.remove(url));
    }
  }

  Future<void> _add(MyInstant it) async {
    final url = it.soundUrl;
    setState(() => _actionError = null);
    try {
      final f = await _fileFor(it);
      if (f == null || !mounted) return;
      setState(() => _busy.add(url));
      final error = await widget.onAdd(f, it);
      if (!mounted) return;
      setState(() {
        if (error == null) {
          _added.add(url);
        } else {
          _actionError = error;
        }
      });
    } on MyInstantsException catch (e) {
      _fail(e.message, keepPreview: true);
    } catch (_) {
      _fail("Couldn't add \"${it.title}\".", keepPreview: true);
    } finally {
      if (mounted) setState(() => _busy.remove(url));
    }
  }

  void _fail(String message, {bool keepPreview = false}) {
    if (mounted) {
      setState(() {
        if (!keepPreview) _previewing = null;
        _actionError = message;
      });
    }
  }

  // --- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: TextBox(
                controller: _query,
                placeholder: 'Search myinstants.com',
                prefix: const Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: Icon(FluentIcons.search, size: 12),
                ),
                onChanged: _onQueryChanged,
                onSubmitted: _searchNow,
              ),
            ),
            const SizedBox(width: 8),
            Button(
              onPressed: _trending,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(FluentIcons.trending12, size: 12),
                  SizedBox(width: 6),
                  Text('Trending'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ..._body(),
        if (_actionError != null) ...[
          const SizedBox(height: 8),
          Text(
            _actionError!,
            style: const TextStyle(fontSize: 12, color: _red),
          ),
        ],
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                'Preview plays on your speakers only. Add copies the sound to '
                'your board.${widget.onSave != null ? ' Save keeps a copy of '
                          'the file.' : ''}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
            HyperlinkButton(
              onPressed: () => _open(Uri.parse('https://www.myinstants.com/')),
              child: const Text('Sounds from myinstants.com'),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _body() {
    final widgets = <Widget>[];
    if (_error != null) {
      widgets.add(
        Row(
          children: [
            Expanded(
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: _red),
              ),
            ),
            if (_errorUrl != null) ...[
              const SizedBox(width: 8),
              Button(
                onPressed: () => _open(_errorUrl!),
                child: const Text('Open in browser'),
              ),
            ],
          ],
        ),
      );
      if (_items.isNotEmpty) widgets.add(const SizedBox(height: 8));
    }
    if (_loading) {
      widgets.add(
        Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: ProgressRing(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              _source == _Source.trending
                  ? 'Loading trending sounds...'
                  : 'Searching...',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      );
    } else if (_source == null && _error == null) {
      widgets.add(
        const Text(
          "Type at least 2 letters to search, or see what's trending.",
          style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      );
    } else if (_items.isEmpty && _error == null) {
      widgets.add(
        Text(
          _source == _Source.search
              ? 'No sounds found for "$_shownQuery".'
              : 'No sounds found.',
          style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      );
    }
    if (_items.isNotEmpty) widgets.add(_list());
    return widgets;
  }

  Widget _list() {
    final count = _items.length + (_hasMore ? 1 : 0);
    return Container(
      height: _listHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        itemCount: count,
        itemBuilder: (context, i) =>
            i < _items.length ? _row(_items[i]) : _moreRow(),
      ),
    );
  }

  Widget _moreRow() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(
      child: _loadingMore
          ? const SizedBox(
              width: 20,
              height: 20,
              child: ProgressRing(strokeWidth: 2.5),
            )
          : Button(onPressed: _loadMore, child: const Text('Load more')),
    ),
  );

  Widget _row(MyInstant it) {
    final url = it.soundUrl;
    final busy = _busy.contains(url);
    final previewing = _previewing == url;
    final added = _isAdded(it);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: it.color != null ? Color(it.color!) : AppColors.accent,
              border: Border.all(color: AppColors.cardBorder),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              it.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (busy) ...[
            const SizedBox(width: 8),
            const SizedBox(
              width: 16,
              height: 16,
              child: ProgressRing(strokeWidth: 2),
            ),
          ],
          const SizedBox(width: 8),
          Tooltip(
            message: previewing
                ? 'Stop the preview'
                : 'Play it on your speakers only',
            child: Button(
              onPressed: busy && !previewing ? null : () => _preview(it),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    previewing ? FluentIcons.stop : FluentIcons.play,
                    size: 11,
                  ),
                  const SizedBox(width: 6),
                  Text(previewing ? 'Stop' : 'Preview'),
                ],
              ),
            ),
          ),
          if (widget.onSave != null) ...[
            const SizedBox(width: 4),
            Tooltip(
              message: 'Save the sound file on this PC',
              child: IconButton(
                icon: const Icon(FluentIcons.download, size: 14),
                onPressed: busy ? null : () => _save(it),
              ),
            ),
          ],
          const SizedBox(width: 8),
          SizedBox(
            width: 76,
            child: added
                ? const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        FluentIcons.check_mark,
                        size: 11,
                        color: AppColors.subtitleText,
                      ),
                      SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Added',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.subtitleText,
                          ),
                        ),
                      ),
                    ],
                  )
                : FilledButton(
                    onPressed: busy ? null : () => _add(it),
                    child: const Text('Add'),
                  ),
          ),
        ],
      ),
    );
  }
}
