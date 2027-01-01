import 'dart:async';
import 'package:flutter/material.dart';
import '../care.dart';
import '../data/plant_guides.dart';
import '../models.dart';
import '../store.dart';
import '../widgets/text_prompt_dialog.dart';

String _ymd(String iso) => iso.length >= 10 ? iso.substring(0, 10) : iso;

/// Re-evaluate local calendar dates even when a care screen stays open.
class _CareView extends StatefulWidget {
  final Widget Function(BuildContext, String) builder;
  const _CareView({required this.builder});

  @override
  State<_CareView> createState() => _CareViewState();
}

class _CareViewState extends State<_CareView> with WidgetsBindingObserver {
  late Timer _midnight;

  void _schedule() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(tomorrow.difference(now), _refresh);
  }

  void _refresh() {
    _midnight.cancel();
    _schedule();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _midnight.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Store.instance,
        builder: (context, _) => widget.builder(context, todayYmd()),
      );
}

class MyPlantsScreen extends StatelessWidget {
  const MyPlantsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return _CareView(
      builder: (context, today) {
        final plants = Store.instance.plants;
        if (plants.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No plants yet. Open the Guide tab, pick a plant, and tap "Start growing".',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final rows = careRows(plants, today);
        final due = rows.where((row) =>
            row.water?.state == WaterState.overdue || row.water?.state == WaterState.today).length;
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          itemCount: rows.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) return _WaterBanner(count: due);
            final row = rows[i - 1];
            final p = row.plant;
            final g = guideById(p.guideId);
            final days = DateTime.now().difference(DateTime.parse(p.plantedOn)).inDays;
            final water = row.water;
            final ready = p.readyIn(g, today);
            final scheme = Theme.of(context).colorScheme;
            final card = Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  leading: Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(g?.emoji ?? '🌱', style: const TextStyle(fontSize: 26)),
                  ),
                  title: Text(p.nickname, style: Theme.of(context).textTheme.titleSmall),
                  isThreeLine: ready != null,
                  subtitle: Text(
                    '${g?.name ?? p.guideId} · day $days · ${p.status}'
                    '${ready == null ? '' : '\n${readyLabel(ready)}'}',
                  ),
                  trailing: water == null
                      ? const Icon(Icons.chevron_right)
                      : _WaterChip(
                          status: water,
                          snoozed: p.snoozedOn == today,
                          onTap: () => _checkSoil(context, p, g),
                        ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => MyPlantDetail(plantId: p.id)),
                  ),
                ),
              ),
            );
            final startsGroup = i == 1 || rows[i - 2].water?.state != water?.state;
            return Column(
              key: ValueKey(p.id),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (startsGroup)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                    child: Semantics(
                      header: true,
                      child: Text(careHeading(water?.state),
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ),
                card,
              ],
            );
          },
        );
      },
    );
  }
}

/// A due reminder is a prompt to check the soil.
class _WaterBanner extends StatelessWidget {
  final int count;
  const _WaterBanner({required this.count});

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox(height: 4);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.primary,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.onPrimary.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(Icons.water_drop_outlined, color: scheme.onPrimary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    count == 1 ? '1 watering check due' : '$count watering checks due',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(color: scheme.onPrimary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tap a water badge to check the soil and decide whether to log watering.',
                    style: TextStyle(color: scheme.onPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _CareAction { skip, snooze, resume, watered }

Future<void> _checkSoil(BuildContext context, MyPlant plant, PlantGuide? guide) async {
  // A new check supersedes any feedback from the previous one.
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  final today = todayYmd();
  final due = plant.watering(guide, today);
  final snoozed = plant.snoozedOn == today;
  final action = await showDialog<_CareAction>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: Text('Check soil for ${plant.nickname}'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('How moist is the soil? A reminder only tracks time.'),
          if (guide != null) ...[
            const SizedBox(height: 12),
            Text(guide.name, style: Theme.of(dialog).textTheme.titleSmall),
            Text(guide.water),
          ],
          const SizedBox(height: 12),
          const Text('Skipping leaves the due date and log unchanged.'),
          if (due != null && due.daysUntil <= 0)
            Text(snoozed
                ? 'Check paused until ${addDays(today, 1)}. '
                  'Original due date: ${due.dueOn}. No watering logged.'
                : 'Snooze pauses this reminder until tomorrow without logging water.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, _CareAction.skip),
          child: const Text('Skip for now'),
        ),
        if (due != null && due.daysUntil <= 0)
          TextButton(
            onPressed: () => Navigator.pop(dialog,
                snoozed ? _CareAction.resume : _CareAction.snooze),
            child: Text(snoozed ? 'Undo snooze' : 'Snooze until tomorrow'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(dialog, _CareAction.watered),
          child: const Text('I watered today'),
        ),
      ],
    ),
  );
  if (action == _CareAction.snooze || action == _CareAction.resume) {
    plant.snoozedOn = action == _CareAction.snooze ? todayYmd() : null;
    await Store.instance.updatePlant();
  } else if (action == _CareAction.watered) {
    await Store.instance.markWatered(plant);
  } else if (action == _CareAction.skip && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('No watering logged for ${plant.nickname}. Due date unchanged.'),
      ),
    );
  }
}

/// Opens the same soil check as the plant detail screen.
class _WaterChip extends StatelessWidget {
  final WateringStatus status;
  final VoidCallback onTap;
  final bool snoozed;
  const _WaterChip({required this.status, required this.onTap, required this.snoozed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status.state) {
      WaterState.overdue => (scheme.errorContainer, scheme.onErrorContainer),
      WaterState.today => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      WaterState.ok => (scheme.surfaceContainerHighest, scheme.onSurface),
    };
    return ActionChip(
      avatar: Icon(Icons.water_drop, size: 16, color: fg),
      label: Text(snoozed ? 'Snoozed' : waterBadge(status), style: TextStyle(color: fg)),
      backgroundColor: bg,
      side: BorderSide.none,
      tooltip: snoozed ? 'Snoozed until tomorrow. Tap to review.' : 'Check soil and log watering',
      onPressed: onTap,
    );
  }
}

class MyPlantDetail extends StatelessWidget {
  final String plantId;
  const MyPlantDetail({super.key, required this.plantId});

  Future<void> _addLog(BuildContext context, MyPlant p) async {
    final text = await showTextPrompt(
      context,
      title: 'Add log entry',
      confirmLabel: 'Save',
      hintText: 'Watered, repotted, new leaf, pests seen...',
      maxLines: 3,
      autofocus: true,
    );
    if (text == null || text.isEmpty) return;
    p.logs.insert(0, LogEntry(DateTime.now().toIso8601String(), text));
    await Store.instance.updatePlant();
  }

  Future<void> _editInterval(BuildContext context, MyPlant p, PlantGuide? g) async {
    final text = await showTextPrompt(
      context,
      title: 'Water every how many days?',
      confirmLabel: 'Save',
      initialText: '${p.wateringInterval(g) ?? ''}',
      labelText: 'Days between waterings',
      hintText: g == null ? null : 'Empty = guide default (${g.waterEveryDays})',
      keyboardType: TextInputType.number,
      autofocus: true,
    );
    if (text == null) return;
    if (text.isEmpty) return Store.instance.setWaterEvery(p, null);
    final days = int.tryParse(text);
    if (days == null || days < 1 || days > 90) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter whole days, from 1 to 90.')),
        );
      }
      return;
    }
    await Store.instance.setWaterEvery(p, days);
  }

  @override
  Widget build(BuildContext context) {
    return _CareView(
      builder: (context, today) {
        final matches = Store.instance.plants.where((x) => x.id == plantId);
        if (matches.isEmpty) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('Plant removed')));
        }
        final p = matches.first;
        final g = guideById(p.guideId);
        final water = p.watering(g, today);
        final ready = p.readyIn(g, today);
        return Scaffold(
          appBar: AppBar(
            title: Text(p.nickname),
            actions: [
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove plant',
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Remove this plant?'),
                      content: const Text('Its log will be deleted too.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await Store.instance.removePlant(p.id);
                    if (context.mounted) Navigator.pop(context);
                  }
                },
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _addLog(context, p),
            icon: const Icon(Icons.edit_note),
            label: const Text('Add log'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              Text('${g?.emoji ?? '🌱'} ${g?.name ?? p.guideId}',
                  style: Theme.of(context).textTheme.titleMedium),
              Text('Started ${_ymd(p.plantedOn)}'),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'growing', label: Text('Growing')),
                  ButtonSegment(value: 'ready', label: Text('Ready to sell')),
                  ButtonSegment(value: 'sold', label: Text('Sold')),
                ],
                selected: {p.status},
                onSelectionChanged: (s) async {
                  p.status = s.first;
                  await Store.instance.updatePlant();
                },
              ),
              const SizedBox(height: 16),
              if (g != null) Text('Water: ${g.water}'),
              if (water != null) ...[
                const SizedBox(height: 8),
                if (p.snoozedOn == today)
                  Text('Check paused until ${addDays(today, 1)}. Original due date: ${water.dueOn}')
                else
                  Text('Next watering: ${waterSentence(water)}'),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => _checkSoil(context, p, g),
                      icon: const Icon(Icons.water_drop),
                      label: const Text('Check soil'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _editInterval(context, p, g),
                      icon: const Icon(Icons.edit, size: 18),
                      label: Text(
                        'Every ${p.wateringInterval(g)} days${p.waterEveryDays == null ? '' : ' (yours)'}',
                      ),
                    ),
                  ],
                ),
              ],
              if (g != null) ...[
                const SizedBox(height: 16),
                Text('Time to sellable: ${g.timeToSell}'),
                if (ready != null) ...[
                  const SizedBox(height: 4),
                  Text(readyLabel(ready)),
                ],
              ],
              const SizedBox(height: 16),
              Text('Log', style: Theme.of(context).textTheme.titleMedium),
              if (p.logs.isEmpty) const Text('No entries yet.'),
              for (final l in p.logs)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.text),
                  subtitle: Text(_ymd(l.date)),
                ),
            ],
          ),
        );
      },
    );
  }
}
