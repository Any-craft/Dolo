import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/models/expense_model.dart';
import '../../../../core/utils/image_compressor_helper.dart';
import '../../../../core/utils/money.dart';
import '../providers/add_expense_provider.dart';
import '../widgets/expense_target_picker.dart';

/// Log an expense with one friend or a group: who paid, and how to split it
/// (equally, exact rupees, percentages, or item by item).
class AddExpenseScreen extends ConsumerStatefulWidget {
  const AddExpenseScreen({super.key, this.target});

  /// Pre-selects who this is with (e.g. when opened from a group).
  final ExpenseTarget? target;

  @override
  ConsumerState<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends ConsumerState<AddExpenseScreen> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  final Map<String, TextEditingController> _exact = {};
  final Map<String, TextEditingController> _percent = {};
  final Map<String, TextEditingController> _itemTitle = {};
  final Map<String, TextEditingController> _itemPrice = {};

  static const List<String> _categories = ['Food', 'Hostel', 'Fuel', 'Printouts', 'Udhar'];

  @override
  void initState() {
    super.initState();
    final t = widget.target;
    if (t != null) {
      Future.microtask(() {
        if (!mounted) return;
        ref.read(addExpenseProvider.notifier).setTarget(t);
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _amount,
      ..._exact.values,
      ..._percent.values,
      ..._itemTitle.values,
      ..._itemPrice.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrl(
          Map<String, TextEditingController> map, String key, String initial) =>
      map.putIfAbsent(key, () => TextEditingController(text: initial));

  void _clearPerPersonInputs() {
    for (final c in [..._exact.values, ..._percent.values]) {
      c.dispose();
    }
    _exact.clear();
    _percent.clear();
  }

  Future<void> _chooseTarget() async {
    final t = await ExpenseTargetPicker.pick(context);
    if (t == null || !mounted) return;
    _clearPerPersonInputs();
    ref.read(addExpenseProvider.notifier).setTarget(t);
  }

  Future<void> _choosePayer(AddExpenseState s) async {
    if (s.participants.isEmpty) return _chooseTarget();
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Who paid?',
                    style: AppTypography.screenTitle
                        .copyWith(color: AppColors.ink(ctx.isDark), fontSize: 20)),
                const SizedBox(height: 8),
                for (final p in s.participants)
                  ListTile(
                    leading: _Avatar(initials: p.isYou ? 'ME' : p.initials),
                    title: Text(p.name),
                    trailing: p.id == s.payerId
                        ? Icon(Icons.check_rounded, color: AppColors.selectedInk(ctx.isDark))
                        : null,
                    onTap: () => Navigator.pop(ctx, p.id),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
    if (id != null && mounted) {
      ref.read(addExpenseProvider.notifier).setPayer(id);
    }
  }

  Future<void> _pickReceipt(ImageSource source) async {
    HapticFeedback.lightImpact();
    final path = await ImageCompressorHelper.pickAndCompressImage(source: source);
    if (!mounted) return;
    if (path != null) {
      ref.read(addExpenseProvider.notifier).setReceiptPath(path);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Receipt attached, compressed under 150 KB')),
      );
    }
  }

  void _showImageSourceDialog() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: AppColors.mint),
              title: const Text('Take a photo of the bill'),
              onTap: () {
                Navigator.pop(ctx);
                _pickReceipt(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: AppColors.mint),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickReceipt(ImageSource.gallery);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    HapticFeedback.mediumImpact();
    final s = ref.read(addExpenseProvider);
    final total = s.effectiveTotal;
    final error = await ref.read(addExpenseProvider.notifier).saveExpense();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (error != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    Navigator.of(context).pop(true);
    final label = s.target!.isPersonal
        ? 'Saved ${formatRs(total)} to your spends'
        : 'Saved ${formatRs(total)} with ${s.target!.name}';
    messenger.showSnackBar(SnackBar(content: Text(label)));
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final s = ref.watch(addExpenseProvider);
    final notifier = ref.read(addExpenseProvider.notifier);
    final split = s.split;
    final personal = s.target?.isPersonal ?? false;
    final tally = !personal && s.splitMode == SplitMode.itemized;

    return Scaffold(
      backgroundColor: AppColors.surface(isDark),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? const [AppColors.darkCockpitGradientStart, AppColors.darkCockpitGradientEnd]
                : const [AppColors.cockpitGradientStart, AppColors.cockpitGradientEnd],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // ── Green header: amount, with whom, who paid ─────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 18),
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Close',
                          icon: const Icon(Icons.close_rounded,
                              color: AppColors.onCockpit),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                        Expanded(
                          child: Text(
                            'New expense',
                            textAlign: TextAlign.center,
                            style: AppTypography.bodySemiBold.copyWith(
                              color: AppColors.onCockpit,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text('Rs ',
                            style: AppTypography.screenTitle.copyWith(
                              color: AppColors.onCockpitMuted,
                              fontSize: 22,
                            )),
                        if (tally)
                          Text(
                            formatAmount(s.effectiveTotal),
                            style: AppTypography.heroBalance
                                .copyWith(fontSize: 46, color: Colors.white),
                          )
                        else
                          IntrinsicWidth(
                            child: TextField(
                              key: const ValueKey('expense_amount'),
                              controller: _amount,
                              keyboardType: TextInputType.number,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              textAlign: TextAlign.center,
                              style: AppTypography.heroBalance
                                  .copyWith(fontSize: 46, color: Colors.white),
                              cursorColor: Colors.white,
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.zero,
                                hintText: '0',
                                hintStyle: AppTypography.heroBalance.copyWith(
                                  fontSize: 46,
                                  color: Colors.white.withValues(alpha: 0.45),
                                ),
                              ),
                              onChanged: (v) =>
                                  notifier.setTotalAmount(int.tryParse(v) ?? 0),
                            ),
                          ),
                      ],
                    ),
                    if (tally)
                      Text('Total of the items below',
                          style: AppTypography.caption.copyWith(
                              color: AppColors.onCockpitMuted, fontSize: 12.5)),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _HeaderChip(
                          key: const ValueKey('expense_with'),
                          icon: personal
                              ? Icons.wallet_outlined
                              : (s.target?.isGroup == true
                                  ? Icons.groups_rounded
                                  : Icons.person_outline_rounded),
                          label: s.target == null
                              ? 'Choose who'
                              : (personal
                                  ? 'Personal expense'
                                  : 'With ${s.target!.name}'),
                          highlight: s.target == null,
                          onTap: _chooseTarget,
                        ),
                        if (s.target != null && !personal)
                          _HeaderChip(
                            key: const ValueKey('expense_payer'),
                            icon: Icons.account_balance_wallet_outlined,
                            label: 'Paid by ${s.payer?.name ?? 'You'}',
                            onTap: () => _choosePayer(s),
                          ),
                      ],
                    ),
                  ],
                ),
              ),

              // ── Sheet ─────────────────────────────────────────────────
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface(isDark),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(AppDimensions.surfaceSheetRadius),
                    ),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(
                            AppDimensions.screenHorizontalPadding,
                            22,
                            AppDimensions.screenHorizontalPadding,
                            16,
                          ),
                          children: [
                            TextField(
                              key: const ValueKey('expense_title'),
                              controller: _title,
                              textCapitalization: TextCapitalization.sentences,
                              style: AppTypography.cardTitle.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.ink(isDark),
                              ),
                              decoration: InputDecoration(
                                hintText: 'What was it for? (Biryani, mess bill...)',
                                hintStyle: AppTypography.caption
                                    .copyWith(color: AppColors.muted(isDark)),
                              ),
                              onChanged: notifier.setTitle,
                            ),
                            const SizedBox(height: 14),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final cat in _categories)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: _Pill(
                                        label: cat,
                                        selected: cat == s.category,
                                        onTap: () => notifier.setCategory(cat),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            if (personal)
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: AppColors.selectedFill(isDark),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Icon(Icons.pie_chart_outline_rounded,
                                        color: AppColors.selectedInk(isDark),
                                        size: 20),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Counts only in your Spends & Analytics. Nothing owed to anyone.',
                                        style: AppTypography.caption.copyWith(
                                          color: AppColors.ink(isDark),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else ...[
                              _SplitTabs(
                                value: s.splitMode,
                                onChanged: (m) {
                                  notifier.setSplitMode(m);
                                  if (m == SplitMode.itemized && s.items.isEmpty) {
                                    notifier.addItem();
                                  }
                                },
                              ),
                              const SizedBox(height: 12),
                              if (s.target == null)
                                _ChooseTargetCard(onTap: _chooseTarget)
                              else
                                ..._modeBody(s, split, notifier),
                              const SizedBox(height: 12),
                              _StatusLine(split: split, hasTarget: s.target != null),
                            ],
                            const SizedBox(height: 14),
                            _ReceiptButton(
                              attached: s.receiptPath != null,
                              onTap: _showImageSourceDialog,
                            ),
                          ],
                        ),
                      ),
                      SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppDimensions.screenHorizontalPadding,
                            4,
                            AppDimensions.screenHorizontalPadding,
                            12,
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            height: AppDimensions.ctaHeight,
                            child: FilledButton(
                              key: const ValueKey('expense_save'),
                              style: FilledButton.styleFrom(
                                backgroundColor: split.isValid
                                    ? AppColors.mint
                                    : AppColors.mint.withValues(alpha: 0.45),
                                foregroundColor: AppColors.textLightPrimary,
                              ),
                              onPressed: s.isSaving ? null : _save,
                              child: s.isSaving
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: AppColors.textLightPrimary),
                                    )
                                  : Text('Save expense',
                                      style: AppTypography.cardTitle.copyWith(
                                        color: AppColors.textLightPrimary,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15,
                                      )),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _modeBody(
      AddExpenseState s, SplitResult split, AddExpenseNotifier notifier) {
    final people = s.participants;
    switch (s.splitMode) {
      case SplitMode.equal:
        return [
          for (final p in people)
            _PersonRow(
              person: p,
              leading: Checkbox(
                value: !s.excluded.contains(p.id),
                onChanged: (_) => notifier.toggleIncluded(p.id),
              ),
              trailing: Text(
                s.excluded.contains(p.id) ? 'Not in' : formatRs(split.shares[p.id] ?? 0),
                style: AppTypography.rupeeAmount.copyWith(
                  fontWeight: FontWeight.w800,
                  color: s.excluded.contains(p.id)
                      ? AppColors.muted(context.isDark)
                      : AppColors.ink(context.isDark),
                ),
              ),
            ),
        ];
      case SplitMode.exact:
        return [
          _FillEvenly(onTap: () {
            notifier.fillEvenly();
            final ex = ref.read(addExpenseProvider).exact;
            for (final p in people) {
              _ctrl(_exact, p.id, '').text = '${ex[p.id] ?? 0}';
            }
          }),
          for (final p in people)
            _PersonRow(
              person: p,
              trailing: _SmallNumberField(
                fieldKey: ValueKey('exact_${p.id}'),
                controller: _ctrl(_exact, p.id, s.exact[p.id]?.toString() ?? ''),
                prefix: 'Rs ',
                onChanged: (v) => notifier.setExact(p.id, int.tryParse(v) ?? 0),
              ),
            ),
        ];
      case SplitMode.percent:
        return [
          _FillEvenly(onTap: () {
            notifier.fillEvenly();
            final pc = ref.read(addExpenseProvider).percent;
            for (final p in people) {
              final v = pc[p.id] ?? 0;
              _ctrl(_percent, p.id, '').text =
                  v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(2);
            }
          }),
          for (final p in people)
            _PersonRow(
              person: p,
              subtitle: split.shares[p.id] == null ? null : formatRs(split.shares[p.id]!),
              trailing: _SmallNumberField(
                fieldKey: ValueKey('percent_${p.id}'),
                controller: _ctrl(_percent, p.id, s.percent[p.id]?.toString() ?? ''),
                suffix: ' %',
                decimal: true,
                onChanged: (v) => notifier.setPercent(p.id, double.tryParse(v) ?? 0),
              ),
            ),
        ];
      case SplitMode.itemized:
        return [
          for (final item in s.items)
            _TallyItemCard(
              item: item,
              people: people,
              titleController: _ctrl(_itemTitle, item.key, item.title),
              priceController:
                  _ctrl(_itemPrice, item.key, item.price == 0 ? '' : '${item.price}'),
              onTitle: (v) => notifier.updateItem(item.key, title: v),
              onPrice: (v) => notifier.updateItem(item.key, price: int.tryParse(v) ?? 0),
              onToggle: (id) {
                final next = {...item.memberIds};
                if (!next.remove(id)) next.add(id);
                notifier.updateItem(item.key, memberIds: next);
              },
              onRemove: () {
                _itemTitle.remove(item.key)?.dispose();
                _itemPrice.remove(item.key)?.dispose();
                notifier.removeItem(item.key);
              },
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: notifier.addItem,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add item'),
            ),
          ),
          if (split.shares.isNotEmpty) ...[
            const SizedBox(height: 4),
            for (final p in people)
              if ((split.shares[p.id] ?? 0) > 0)
                _PersonRow(
                  person: p,
                  trailing: Text(formatRs(split.shares[p.id]!),
                      style: AppTypography.rupeeAmount.copyWith(
                        fontWeight: FontWeight.w800,
                        color: AppColors.ink(context.isDark),
                      )),
                ),
          ],
        ];
    }
  }
}

// ── Small building blocks ────────────────────────────────────────────────

class _HeaderChip extends StatelessWidget {
  const _HeaderChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlight ? Colors.white : AppColors.glassTriadBg,
      shape: StadiumBorder(
        side: BorderSide(color: highlight ? Colors.white : AppColors.glassTriadBorder),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 16,
                  color: highlight ? AppColors.cockpitGradientEnd : AppColors.onCockpit),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 170),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: highlight ? AppColors.cockpitGradientEnd : AppColors.onCockpit,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              Icon(Icons.expand_more_rounded,
                  size: 18,
                  color: highlight ? AppColors.cockpitGradientEnd : AppColors.onCockpit),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppDimensions.pillRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.mint : AppColors.pill(isDark),
          borderRadius: BorderRadius.circular(AppDimensions.pillRadius),
        ),
        child: Text(label,
            style: AppTypography.caption.copyWith(
              color: selected ? AppColors.textLightPrimary : AppColors.muted(isDark),
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              fontSize: 13,
            )),
      ),
    );
  }
}

class _SplitTabs extends StatelessWidget {
  const _SplitTabs({required this.value, required this.onChanged});
  final SplitMode value;
  final ValueChanged<SplitMode> onChanged;

  static const _labels = {
    SplitMode.equal: 'Equal',
    SplitMode.exact: 'Exact',
    SplitMode.percent: 'Percent',
    SplitMode.itemized: 'Tally',
  };

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.pill(isDark),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (final e in _labels.entries)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onChanged(e.key);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: e.key == value
                        ? (isDark ? AppColors.darkPillActive : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(e.value,
                      style: AppTypography.caption.copyWith(
                        color: e.key == value ? AppColors.ink(isDark) : AppColors.muted(isDark),
                        fontWeight: e.key == value ? FontWeight.w800 : FontWeight.w600,
                        fontSize: 13,
                      )),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.initials});
  final String initials;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.selectedFill(isDark),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(initials,
          style: AppTypography.cardTitle.copyWith(
            color: AppColors.selectedInk(isDark),
            fontWeight: FontWeight.w800,
            fontSize: 14,
          )),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({
    required this.person,
    required this.trailing,
    this.leading,
    this.subtitle,
  });
  final Participant person;
  final Widget trailing;
  final Widget? leading;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.pill(isDark))),
      ),
      child: Row(
        children: [
          if (leading != null) leading!,
          _Avatar(initials: person.isYou ? 'ME' : person.initials),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(person.name,
                    style: AppTypography.cardTitle.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink(isDark),
                    )),
                if (subtitle != null)
                  Text(subtitle!,
                      style: AppTypography.caption
                          .copyWith(color: AppColors.muted(isDark), fontSize: 12)),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

class _SmallNumberField extends StatelessWidget {
  const _SmallNumberField({
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
    this.prefix,
    this.suffix,
    this.decimal = false,
  });
  final Key fieldKey;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String? prefix;
  final String? suffix;
  final bool decimal;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return SizedBox(
      width: 110,
      child: TextField(
        key: fieldKey,
        controller: controller,
        textAlign: TextAlign.end,
        keyboardType: TextInputType.numberWithOptions(decimal: decimal),
        inputFormatters: [
          decimal
              ? FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}'))
              : FilteringTextInputFormatter.digitsOnly,
        ],
        style: AppTypography.rupeeAmount.copyWith(
          fontWeight: FontWeight.w800,
          color: AppColors.ink(isDark),
        ),
        decoration: InputDecoration(
          isDense: true,
          hintText: '0',
          prefixText: prefix,
          suffixText: suffix,
          filled: true,
          fillColor: AppColors.surfaceAlt(isDark),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
        ),
        onChanged: onChanged,
      ),
    );
  }
}

class _FillEvenly extends StatelessWidget {
  const _FillEvenly({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: onTap,
          icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
          label: const Text('Fill evenly'),
        ),
      );
}

class _TallyItemCard extends StatelessWidget {
  const _TallyItemCard({
    required this.item,
    required this.people,
    required this.titleController,
    required this.priceController,
    required this.onTitle,
    required this.onPrice,
    required this.onToggle,
    required this.onRemove,
  });

  final TallyItem item;
  final List<Participant> people;
  final TextEditingController titleController;
  final TextEditingController priceController;
  final ValueChanged<String> onTitle;
  final ValueChanged<String> onPrice;
  final ValueChanged<String> onToggle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt(isDark),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: titleController,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Item (Biryani, Chai...)',
                    isDense: true,
                    border: InputBorder.none,
                  ),
                  onChanged: onTitle,
                ),
              ),
              SizedBox(
                width: 96,
                child: TextField(
                  controller: priceController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textAlign: TextAlign.end,
                  decoration: const InputDecoration(
                    hintText: '0',
                    prefixText: 'Rs ',
                    isDense: true,
                    border: InputBorder.none,
                  ),
                  onChanged: onPrice,
                ),
              ),
              IconButton(
                tooltip: 'Remove item',
                onPressed: onRemove,
                icon: Icon(Icons.close_rounded, size: 18, color: AppColors.muted(isDark)),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in people)
                FilterChip(
                  label: Text(p.name),
                  selected: item.memberIds.contains(p.id),
                  onSelected: (_) => onToggle(p.id),
                  showCheckmark: false,
                  selectedColor: AppColors.selectedFill(isDark),
                  labelStyle: AppTypography.caption.copyWith(
                    color: item.memberIds.contains(p.id)
                        ? AppColors.selectedInk(isDark)
                        : AppColors.muted(isDark),
                    fontWeight: FontWeight.w700,
                  ),
                  side: BorderSide(
                    color: item.memberIds.contains(p.id)
                        ? AppColors.mint
                        : AppColors.border(isDark),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChooseTargetCard extends StatelessWidget {
  const _ChooseTargetCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Material(
      color: AppColors.selectedFill(isDark),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.group_add_outlined, color: AppColors.selectedInk(isDark)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Choose a friend or group to split this with',
                  style: AppTypography.cardTitle.copyWith(
                    color: AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: AppColors.selectedInk(isDark)),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.split, required this.hasTarget});
  final SplitResult split;
  final bool hasTarget;

  @override
  Widget build(BuildContext context) {
    if (!hasTarget) return const SizedBox.shrink();
    final isDark = context.isDark;
    final ok = split.isValid;
    return Row(
      children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
            size: 18,
            color: ok ? AppColors.selectedInk(isDark) : AppColors.roseInk(isDark)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            ok ? 'Split adds up' : split.problem!,
            key: const ValueKey('expense_status'),
            style: AppTypography.caption.copyWith(
              color: ok ? AppColors.selectedInk(isDark) : AppColors.roseInk(isDark),
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}

class _ReceiptButton extends StatelessWidget {
  const _ReceiptButton({required this.attached, required this.onTap});
  final bool attached;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        shape: const StadiumBorder(),
        side: BorderSide(color: AppColors.border(isDark)),
        foregroundColor: AppColors.muted(isDark),
      ),
      icon: Icon(attached ? Icons.check_circle_rounded : Icons.camera_alt_outlined,
          size: 18, color: attached ? AppColors.mint : null),
      label: Text(attached ? 'Receipt attached' : 'Attach receipt (optional)'),
    );
  }
}
