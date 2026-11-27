import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/repo.dart';
import '../../core/theme.dart';
import '../../services/incidents.dart';
import '../specs.dart';
import '../widgets/common.dart';
import '../widgets/entity.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  double? feedDays;
  int low = 0, expiring = 0;
  int _key = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    feedDays = await AlertScanner.feedDaysLeft(st.farmId);
    final items = await Repo.i.query('inventory_items', where: 'farm_id = ?', args: [st.farmId]);
    final soon = DateTime.now().add(const Duration(days: 30));
    low = items.where((i) => Repo.d(i['min_qty']) != null && (Repo.d(i['qty']) ?? 0) <= Repo.d(i['min_qty'])!).length;
    expiring = items.where((i) => Repo.dt(i['expiry'])?.isBefore(soon) == true).length;
    if (mounted) setState(() => _key++);
  }

  @override
  Widget build(BuildContext context) {
    return EntityListScreen(
      key: ValueKey(_key),
      spec: Specs.inventory,
      onOpen: (c, r) async {
        await Navigator.push(c, MaterialPageRoute(builder: (_) => InventoryItemScreen(id: r['id'] as int)));
        _load();
      },
      headerWidgets: [
        Row(children: [
          Expanded(
              child: KpiTile(
                  label: context.tr('أيام العلف المتبقية (حسب الاستهلاك الفعلي)', 'Feed days left (actual use)'),
                  value: feedDays == null ? '-' : fmt(feedDays),
                  icon: Icons.grass,
                  color: (feedDays ?? 99) < 7 ? AppColors.danger : null)),
          Expanded(child: KpiTile(label: context.tr('أصناف منخفضة', 'Low items'), value: '$low', icon: Icons.trending_down, color: low > 0 ? AppColors.warning : null)),
          Expanded(child: KpiTile(label: context.tr('تنتهي خلال 30 يوماً', 'Expiring ≤30 d'), value: '$expiring', icon: Icons.event_busy, color: expiring > 0 ? AppColors.warning : null)),
        ]),
        if (feedDays == null)
          InfoBanner(context.tr('لحساب موعد نفاد العلف: سجّل صنف علف (فئة أعلاف جاهزة) وسجّل العلف المقدم يومياً لثلاثة أيام على الأقل.',
              'To forecast feed run-out: add a feed item (category Feed) and log daily feeding for at least 3 days.'), color: AppColors.grey),
      ],
    );
  }
}

class InventoryItemScreen extends StatefulWidget {
  final int id;
  const InventoryItemScreen({super.key, required this.id});
  @override
  State<InventoryItemScreen> createState() => _InventoryItemScreenState();
}

class _InventoryItemScreenState extends State<InventoryItemScreen> {
  DbRow? item;
  List<DbRow> moves = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    item = await Repo.i.get('inventory_items', widget.id);
    moves = await Repo.i.query('inventory_moves', where: 'item_id = ?', args: [widget.id], orderBy: 'id DESC');
    if (mounted) setState(() {});
  }

  Future<void> _move(bool incoming) async {
    final st = context.read<AppState>();
    final qty = TextEditingController(), cost = TextEditingController(), reason = TextEditingController();
    bool expense = incoming;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(incoming ? context.tr('إضافة/شراء', 'Add / purchase') : context.tr('صرف/استهلاك', 'Issue / use')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: '${context.tr('الكمية', 'Quantity')} (${item!['unit'] ?? ''})')),
            TextField(controller: reason, decoration: InputDecoration(labelText: context.tr('السبب/المورد', 'Reason / supplier'))),
            if (incoming) ...[
              TextField(controller: cost, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: context.tr('التكلفة الإجمالية', 'Total cost'))),
              CheckboxListTile(value: expense, onChanged: (v) => set(() => expense = v ?? false), title: Text(context.tr('تسجيلها كمصروف', 'Record as expense'))),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(context.tr('إلغاء', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(context.tr('حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final q = double.tryParse(qty.text.replaceAll(',', '.'));
    if (q == null || q <= 0) return;
    final change = incoming ? q : -q;
    await Repo.i.update('inventory_items', widget.id, {'qty': (Repo.d(item!['qty']) ?? 0) + change});
    await Repo.i.insert('inventory_moves', {'item_id': widget.id, 'date': Repo.dayIso(DateTime.now()), 'qty_change': change, 'reason': reason.text.trim()});
    final tc = double.tryParse(cost.text.replaceAll(',', '.'));
    if (incoming && tc != null && tc > 0) {
      await Repo.i.update('inventory_items', widget.id, {'cost_per_unit': tc / q});
      if (expense) {
        final cat = item!['category'] as String?;
        await Repo.i.insert('transactions', {
          'farm_id': st.farmId,
          'date': Repo.dayIso(DateTime.now()),
          'type': 'expense',
          'category': cat == 'feed' || cat == 'raw' ? 'feed' : (cat == 'medicine' || cat == 'vaccine' ? 'vet' : (cat == 'cages' ? 'cages' : 'other')),
          'amount': tc,
          'currency': st.currency,
          'description': '${item!['name']} × $q',
          'counterparty': reason.text.trim(),
          'paid': 1,
        });
      }
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final x = item;
    final st = context.watch<AppState>();
    if (x == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(title: Text('${x['name']}'), actions: [
        if (st.canEdit)
          IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => EntityFormScreen(spec: Specs.inventory, row: x)));
                _load();
              }),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Text('${x['qty']} ${x['unit'] ?? ''}', style: Theme.of(context).textTheme.headlineMedium),
        Text('${context.tr('حد التنبيه', 'Alert threshold')}: ${x['min_qty'] ?? '-'} • ${context.tr('الصلاحية', 'Expiry')}: ${x['expiry'] ?? '-'} • ${context.tr('تكلفة الوحدة', 'Unit cost')}: ${fmt(Repo.d(x['cost_per_unit']), digits: 3)}'),
        const SizedBox(height: 10),
        if (st.canEdit)
          Row(children: [
            Expanded(child: FilledButton.icon(onPressed: () => _move(true), icon: const Icon(Icons.add), label: Text(context.tr('إضافة', 'Add')))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(onPressed: () => _move(false), icon: const Icon(Icons.remove), label: Text(context.tr('صرف', 'Issue')))),
          ]),
        SectionTitle(context.tr('الحركات', 'Movements')),
        for (final m in moves)
          ListTile(
            dense: true,
            leading: Icon((Repo.d(m['qty_change']) ?? 0) >= 0 ? Icons.call_received : Icons.call_made),
            title: Text('${m['date']} — ${m['qty_change']}'),
            subtitle: Text('${m['reason'] ?? ''}'),
          ),
      ]),
    );
  }
}
