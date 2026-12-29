import 'package:flutter/material.dart';
import '../data/plant_guides.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/sun_band.dart';
import '../widgets/text_prompt_dialog.dart';

/// Verdict colours as (background, foreground). Every verdict also has a text label.
(Color, Color) verdictColors(BuildContext context, Verdict v) {
  final s = Theme.of(context).colorScheme;
  switch (v) {
    case Verdict.good:
      return (s.primaryContainer, s.onPrimaryContainer);
    case Verdict.maybe:
      return (sunAmber, onSunAmber);
    case Verdict.poor:
      return (s.errorContainer, s.onErrorContainer);
  }
}

String verdictLabel(Verdict v) {
  switch (v) {
    case Verdict.good:
      return 'Good fit';
    case Verdict.maybe:
      return 'Maybe';
    case Verdict.poor:
      return 'Poor fit';
  }
}

class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key});

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _refreshSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Store.instance,
      builder: (context, _) {
        final hrs = Store.instance.sunHours;
        final query = _search.text.trim().toLowerCase();
        final matches = [
          for (final guide in plantGuides)
            if (guide.name.toLowerCase().contains(query))
              (guide: guide, fit: checkFit(guide, hrs)),
        ];
        // Keep the original guide order within each verdict.
        final ranked = [
          for (final verdict in [Verdict.good, Verdict.maybe, Verdict.poor])
            ...matches.where((item) => item.fit.verdict == verdict),
        ];

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => _refreshSearch(),
                decoration: InputDecoration(
                  labelText: 'Search by plant name',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            _refreshSearch();
                          },
                        ),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: ranked.isEmpty ? 2 : ranked.length + 1,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                itemBuilder: (context, i) {
                  if (i == 0) return _SunSettings(hrs: hrs);
                  if (ranked.isEmpty) {
                    return const Center(child: Text('No plants found. Try another name.'));
                  }
                  final (guide: g, :fit) = ranked[i - 1];
                  final (bg, fg) = verdictColors(context, fit.verdict);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        leading: _EmojiTile(g.emoji),
                        title: Text(g.name, style: Theme.of(context).textTheme.titleSmall),
                        subtitle: Text('${g.difficulty} · ${g.timeToSell}'),
                        trailing: Chip(
                          label: Text(verdictLabel(fit.verdict)),
                          backgroundColor: bg,
                          labelStyle: TextStyle(color: fg, fontWeight: FontWeight.w700),
                          side: BorderSide.none,
                        ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(builder: (_) => PlantDetailScreen(guide: g)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SunSettings extends StatelessWidget {
  final double hrs;
  const _SunSettings({required this.hrs});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: ExpansionTile(
          key: const PageStorageKey('guide-sun'),
          title: Text('Direct afternoon sun: ${hrs.toStringAsFixed(1)} hrs/day'),
          subtitle: const Text(
            'Best fit first. Estimates use direct sun hours and each plant’s heat sensitivity.',
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            SunBand(sunHours: hrs),
            Slider(
              value: hrs,
              min: 0,
              max: 8,
              divisions: 16,
              label: '${hrs.toStringAsFixed(1)} hrs',
              onChanged: Store.instance.setSunHours,
            ),
            const Text(
              'Count only direct sunlight, excluding bright shade. '
              'These general estimates do not account for local temperature or wind.',
            ),
          ],
        ),
      ),
    );
  }
}

class _EmojiTile extends StatelessWidget {
  final String emoji;
  const _EmojiTile(this.emoji);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(emoji, style: const TextStyle(fontSize: 26)),
    );
  }
}

class PlantDetailScreen extends StatelessWidget {
  final PlantGuide guide;
  const PlantDetailScreen({super.key, required this.guide});

  Future<void> _startGrowing(BuildContext context) async {
    final nickname = await showTextPrompt(
      context,
      title: 'Start growing',
      confirmLabel: 'Add',
      initialText: guide.name.split(' ').first,
      labelText: 'Nickname for this plant/batch',
    );
    if (nickname == null || nickname.isEmpty) return;
    await Store.instance.addPlant(MyPlant(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      guideId: guide.id,
      nickname: nickname,
      plantedOn: DateTime.now().toIso8601String(),
    ));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Added to My plants')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fit = checkFit(guide, Store.instance.sunHours);
    final (bg, fg) = verdictColors(context, fit.verdict);
    final hrs = Store.instance.sunHours;
    return Scaffold(
      appBar: AppBar(title: Text(guide.name)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _startGrowing(context),
        icon: const Icon(Icons.add),
        label: const Text('Start growing'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
                    child: Text(
                      verdictLabel(fit.verdict),
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'For afternoon-only sun: ${fit.headline}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  SunBand(sunHours: hrs, needMin: guide.minAfternoonHrs, needMax: guide.maxAfternoonHrs),
                  const SizedBox(height: 12),
                  for (final t in fit.tips) Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $t'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _section(context, 'Water', guide.water),
          _section(context, 'Soil', guide.soil),
          _section(context, 'Time to sellable', guide.timeToSell),
          _section(context, 'Selling note', guide.sellNote),
          const SizedBox(height: 8),
          Text('How to start', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          for (var i = 0; i < guide.steps.length; i++)
            ListTile(
              dense: true,
              leading: CircleAvatar(radius: 12, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
              title: Text(guide.steps[i]),
            ),
          const SizedBox(height: 8),
          const Text(
            'General guidance only. Your own results at your own spot are the best teacher.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Text(body),
        ],
      ),
    );
  }
}
