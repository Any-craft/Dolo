import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/utils/money.dart';
import '../../data/people_repository.dart';
import '../providers/people_provider.dart';

/// Bottom sheet to choose a friend, with search and "Add someone new".
/// Resolves to the chosen (or newly added) person, or null if dismissed.
class PersonPicker extends ConsumerStatefulWidget {
  const PersonPicker({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  static Future<Person?> pick(
    BuildContext context, {
    String title = 'Choose a person',
    String? subtitle,
  }) {
    return showModalBottomSheet<Person>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PersonPicker(title: title, subtitle: subtitle),
    );
  }

  @override
  ConsumerState<PersonPicker> createState() => _PersonPickerState();
}

class _PersonPickerState extends ConsumerState<PersonPicker> {
  final _search = TextEditingController();
  bool _adding = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final people = ref.watch(peopleProvider);
    final q = _search.text.trim().toLowerCase();

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: _adding
                ? _AddPersonForm(
                    initialName: _search.text.trim(),
                    onCancel: () => setState(() => _adding = false),
                    onAdded: (p) {
                      ref.invalidate(peopleProvider);
                      Navigator.pop(context, p);
                    },
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title,
                          style: AppTypography.screenTitle.copyWith(
                              color: AppColors.ink(isDark), fontSize: 22)),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(widget.subtitle!,
                            style: AppTypography.caption.copyWith(
                                color: AppColors.muted(isDark), fontSize: 14)),
                      ],
                      const SizedBox(height: 14),
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Search by name',
                          prefixIcon: const Icon(Icons.search_rounded),
                          filled: true,
                          fillColor: AppColors.surfaceAlt(isDark),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _AddNewTile(onTap: () => setState(() => _adding = true)),
                      const SizedBox(height: 8),
                      Flexible(
                        child: people.when(
                          loading: () => const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()),
                          ),
                          error: (_, __) => Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text("Couldn't load your people.",
                                style: TextStyle(color: AppColors.muted(isDark))),
                          ),
                          data: (list) {
                            final shown = q.isEmpty
                                ? list
                                : list
                                    .where((p) => p.name.toLowerCase().contains(q))
                                    .toList();
                            if (shown.isEmpty) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 20),
                                child: Text(
                                  list.isEmpty
                                      ? 'No one here yet. Add your first friend above.'
                                      : 'No one called "${_search.text.trim()}". Add them as someone new.',
                                  textAlign: TextAlign.center,
                                  style: AppTypography.caption.copyWith(
                                      color: AppColors.muted(isDark), fontSize: 13.5),
                                ),
                              );
                            }
                            return ListView.separated(
                              shrinkWrap: true,
                              itemCount: shown.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (_, i) => PersonTile(
                                person: shown[i],
                                onTap: () => Navigator.pop(context, shown[i]),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _AddNewTile extends StatelessWidget {
  const _AddNewTile({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Material(
      color: AppColors.selectedFill(isDark),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.person_add_alt_1_rounded,
                  color: AppColors.selectedInk(isDark)),
              const SizedBox(width: 12),
              Text('Add someone new',
                  style: AppTypography.cardTitle.copyWith(
                    color: AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w800,
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

/// A person row with avatar initials and their balance.
class PersonTile extends StatelessWidget {
  const PersonTile({super.key, required this.person, required this.onTap});
  final Person person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final b = person.balance;
    return Material(
      color: AppColors.surfaceAlt(isDark),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.selectedFill(isDark),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(person.initials,
                    style: AppTypography.cardTitle.copyWith(
                      color: AppColors.selectedInk(isDark),
                      fontWeight: FontWeight.w800,
                    )),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(person.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.cardTitle.copyWith(
                          color: AppColors.ink(isDark),
                          fontWeight: FontWeight.w700,
                        )),
                    if (person.phone != null)
                      Text(person.phone!,
                          style: AppTypography.caption.copyWith(
                              color: AppColors.muted(isDark), fontSize: 12)),
                  ],
                ),
              ),
              if (b != 0)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatRs(b.abs()),
                      style: AppTypography.rupeeAmount.copyWith(
                        color: b > 0
                            ? (isDark ? AppColors.mintTextDark : AppColors.mintTextLight)
                            : AppColors.roseInk(isDark),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(b > 0 ? "You'll get" : "You'll give",
                        style: AppTypography.caption.copyWith(
                            color: AppColors.muted(isDark), fontSize: 11)),
                  ],
                )
              else
                Text('Settled',
                    style: AppTypography.caption.copyWith(
                        color: AppColors.muted(isDark), fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddPersonForm extends StatefulWidget {
  const _AddPersonForm({
    required this.initialName,
    required this.onCancel,
    required this.onAdded,
  });
  final String initialName;
  final VoidCallback onCancel;
  final ValueChanged<Person> onAdded;

  @override
  State<_AddPersonForm> createState() => _AddPersonFormState();
}

class _AddPersonFormState extends State<_AddPersonForm> {
  late final _name = TextEditingController(text: widget.initialName);
  final _phone = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final p = await PeopleRepository.add(name: _name.text, phone: _phone.text);
      if (!mounted) return;
      widget.onAdded(p);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't save. Try again.")),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Form(
      key: _formKey,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: _saving ? null : widget.onCancel,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                Text('Add someone new',
                    style: AppTypography.screenTitle.copyWith(
                        color: AppColors.ink(isDark), fontSize: 20)),
              ],
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const ValueKey('add_person_name'),
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'Sheeda',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Enter their name' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('add_person_phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: 'WhatsApp number (optional)',
                hintText: '0300 1234567',
                prefixIcon: Icon(Icons.phone_outlined),
              ),
              validator: (v) {
                final d = (v ?? '').replaceAll(RegExp(r'\D'), '');
                if (d.isEmpty) return null;
                return d.length >= 10 && d.length <= 13
                    ? null
                    : 'Use a number like 0300 1234567';
              },
              onFieldSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 8),
            Text(
              "They don't need Dolo. The number is only used to send WhatsApp reminders.",
              style: AppTypography.caption
                  .copyWith(color: AppColors.muted(isDark), fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Add person'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
