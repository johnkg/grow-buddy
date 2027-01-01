import 'package:flutter/material.dart';
import '../data/plant_guides.dart';
import '../models.dart';
import '../store.dart';
import '../spot.dart';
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
                        subtitle: Text('${g.difficulty} · Est. ${g.timeToSell}'),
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
          title: Text('${Store.instance.activeSpot.name}\nDirect afternoon sun: ${hrs.toStringAsFixed(1)} hrs/day'),
          subtitle: const Text(
            'Estimated fit uses direct sun hours and assumed heat sensitivity. Sale times are rough estimates.',
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            _SpotControls(spot: Store.instance.activeSpot),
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

class _SpotControls extends StatelessWidget {
  final GrowingSpot spot;
  const _SpotControls({required this.spot});

  Future<void> _edit(BuildContext context, GrowingSpot? original) async {
    final spot = await showDialog<GrowingSpot>(
      context: context,
      builder: (_) => _SpotDialog(original: original),
    );
    if (spot != null) {
      await Store.instance.selectSpot(spot, replaceActive: original != null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = Store.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (store.spots.length > 1)
          DropdownButton<GrowingSpot>(
            isExpanded: true,
            value: spot,
            onChanged: (value) {
              if (value != null) store.selectSpot(value);
            },
            items: [
              for (final entry in store.spots)
                DropdownMenuItem(
                  value: entry,
                  child: Text(entry.name, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        Wrap(
          children: [
            TextButton(onPressed: () => _edit(context, spot), child: const Text('Edit spot')),
            TextButton(onPressed: () => _edit(context, null), child: const Text('Add spot')),
          ],
        ),
        ..._spotNotes(spot),
        const SizedBox(height: 12),
      ],
    );
  }
}

List<Widget> _spotNotes(GrowingSpot spot) => [
      if (spot.exposure case final SunExposure exposure)
        Text('Sunlight: ${exposure.label}'),
      if (spot.hasDrainageHoles case final bool holes)
        Text('Pot drainage holes: ${holes ? 'Yes' : 'No'}'),
      if (spot.shade.trim().isNotEmpty) Text('Shade: ${spot.shade}'),
      if (spot.heat.trim().isNotEmpty) Text('Heat: ${spot.heat}'),
    ];

class _SpotDialog extends StatefulWidget {
  final GrowingSpot? original;
  const _SpotDialog({required this.original});

  @override
  State<_SpotDialog> createState() => _SpotDialogState();
}

class _SpotDialogState extends State<_SpotDialog> {
  final _form = GlobalKey<FormState>();
  late SunExposure? _exposure = widget.original?.exposure;
  late bool? _holes = widget.original?.hasDrainageHoles;
  late double _hours = widget.original?.hours ?? Store.instance.sunHours;
  String _name = '', _shade = '', _heat = '';

  void _save() {
    if (!_form.currentState!.validate()) return;
    _form.currentState!.save();
    Navigator.pop(context, GrowingSpot(_name, _hours, shade: _shade, heat: _heat,
        hasDrainageHoles: _holes, exposure: _exposure));
  }

  @override
  Widget build(BuildContext context) {
    final original = widget.original;
    return AlertDialog(
      scrollable: true,
      title: Text(original == null ? 'New growing spot' : 'Edit growing spot'),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: original?.name,
              decoration: const InputDecoration(labelText: 'Spot name'),
              validator: (value) {
                final name = value!.trim().toLowerCase();
                if (name.isEmpty) return 'Enter a name';
                if (Store.instance.spots.any((s) => s != original && s.name.toLowerCase() == name)) {
                  return 'Choose a different name';
                }
                return null;
              },
              onSaved: (value) => _name = value!.trim(),
            ),
            const SizedBox(height: 12),
            Text('Direct afternoon sun: ${_hours.toStringAsFixed(1)} hrs/day'),
            Slider(
              min: 0,
              max: 8,
              divisions: 16,
              value: _hours,
              onChanged: (value) => setState(() => _hours = value),
            ),
            const Text('Typical sunlight at plant level (optional)'),
            DropdownButton<SunExposure?>(
              isExpanded: true,
              value: _exposure,
              key: const Key('sunExposure'),
              items: [
                const DropdownMenuItem<SunExposure?>(child: Text('Not set')),
                for (final exposure in SunExposure.values)
                  DropdownMenuItem<SunExposure?>(
                    value: exposure,
                    child: Text(exposure.label),
                  ),
              ],
              onChanged: (value) => setState(() => _exposure = value),
            ),
            const Text('This observation does not change your direct sun hours.'),
            const SizedBox(height: 12),
            const Text('Pot drainage holes (optional)'),
            Wrap(
              spacing: 8,
              children: [
                for (final choice in const <bool?, String>{null: 'Unset', true: 'Yes', false: 'No'}.entries)
                  ChoiceChip(
                    label: Text(choice.value),
                    selected: _holes == choice.key,
                    onSelected: (_) => setState(() => _holes = choice.key),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text('Leave unset for garden beds or if unsure. These details do not change ratings or reminders.'),
            TextFormField(
              initialValue: original?.shade,
              decoration: const InputDecoration(labelText: 'Shade notes'),
              onSaved: (value) => _shade = value!.trim(),
            ),
            TextFormField(
              initialValue: original?.heat,
              decoration: const InputDecoration(labelText: 'Heat notes'),
              onSaved: (value) => _heat = value!.trim(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save spot')),
      ],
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
    final source = guide.careSource;
    final spot = Store.instance.activeSpot;
    final notes = _spotNotes(spot);
    final hrs = spot.hours;
    final fit = checkFit(guide, hrs);
    final (bg, fg) = verdictColors(context, fit.verdict);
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
          if (source != null) ...[
            Text('Care guide', style: Theme.of(context).textTheme.titleLarge),
            Text(source.species, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 12),
            _section(context, 'Light', source.light),
            _section(context, 'Water', guide.water),
            _section(context, 'Soil', guide.soil),
            Text(source.publisher, style: Theme.of(context).textTheme.titleSmall),
            SelectableText(source.url, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            const Text('This source covers light, water and soil only. The afternoon sun rating below is a separate app estimate.'),
            const Divider(height: 32),
          ],
          if (notes.isNotEmpty) ...[
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your notes for ${spot.name}',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    ...notes,
                    if (spot.exposure case final SunExposure exposure) ...[
                      const SizedBox(height: 12),
                      Text('Checking light indoors', style: Theme.of(context).textTheme.titleSmall),
                      Text(switch (exposure) {
                        SunExposure.direct =>
                          'Sunlight falls directly on the leaves and can cast a sharp shadow.',
                        SunExposure.brightIndirect =>
                          'The spot is bright but sunbeams miss the leaves. Shadows may have soft edges.',
                        SunExposure.low =>
                          'A faint shadow can be a sign of low light.',
                      }),
                      const SizedBox(height: 4),
                      Text('NC State Extension · Light Considerations for Indoor Plants',
                          style: Theme.of(context).textTheme.bodySmall),
                      SelectableText(
                        'https://richmond.ces.ncsu.edu/news/light-considerations-for-indoor-plants/',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    if (spot.hasDrainageHoles case final bool holes) ...[
                      const SizedBox(height: 12),
                      Text('For ordinary pots', style: Theme.of(context).textTheme.titleSmall),
                      Text(holes
                          ? 'Let excess water drain out. Empty the saucer after watering.'
                          : 'Water can collect around the roots. Consider a removable inner pot with drainage holes.'),
                      const SizedBox(height: 4),
                      Text('Illinois Extension · Container Drainage Options',
                          style: Theme.of(context).textTheme.bodySmall),
                      SelectableText(
                        'https://extension.illinois.edu/container-gardens/container-drainage-options',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      'These observations do not change the fit rating or watering reminders.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text('Grow Buddy estimates', style: Theme.of(context).textTheme.titleMedium),
          const Text(
            'Afternoon sun ranges, heat tolerance, watering reminders and sale times '
            'are rough estimates. Check the soil before watering.',
          ),
          const SizedBox(height: 8),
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
          if (source == null) ...[
            const Text('General care notes · No source listed'),
            const SizedBox(height: 8),
            _section(context, 'Water', guide.water),
            _section(context, 'Soil', guide.soil),
          ],
          _section(context, 'Estimated time to sell', guide.timeToSell),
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
