import 'package:material_ui/material_ui.dart';

import '../models/leave_status.dart';
import '../models/session_user.dart';
import '../models/student_record.dart';
import '../services/student_directory.dart';
import '../services/warden_service.dart';
import '../theme/app_theme.dart';
import '../widgets/warden_dialogs.dart';

class WardenDashboardScreen extends StatefulWidget {
  const WardenDashboardScreen({
    required this.session,
    required this.directory,
    required this.wardenService,
    super.key,
  });

  final SessionUser session;
  final StudentDirectory directory;
  final WardenService wardenService;

  @override
  State<WardenDashboardScreen> createState() => _WardenDashboardScreenState();
}

class _WardenDashboardScreenState extends State<WardenDashboardScreen> {
  final _searchController = TextEditingController();
  LeaveStatus? _statusFilter;
  int? _yearFilter;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _syncOverdue(silent: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _syncOverdue({bool silent = false}) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final count = await widget.wardenService.syncOverdueLeaves();
      if (!mounted || silent) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Marked $count overdue student(s) as Not entered.'
                : 'No overdue leaves found.',
          ),
        ),
      );
    } on WardenFailure catch (e) {
      if (!mounted || silent) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<StudentRecord>>(
      stream: widget.directory.watchAllStudents(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Could not load students. Check the Firestore emulator and warden permissions.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final allStudents = snapshot.data!;
        final yearScoped = _yearFilter == null
            ? allStudents
            : allStudents.where((s) => s.year == _yearFilter).toList();

        final counts = <LeaveStatus, int>{
          for (final status in LeaveStatus.values) status: 0,
        };
        for (final s in yearScoped) {
          counts[s.status] = (counts[s.status] ?? 0) + 1;
        }

        final notEnteredTotal =
            allStudents.where((s) => s.status == LeaveStatus.notEntered).length;

        final query = _searchController.text.trim().toUpperCase();
        final filtered = yearScoped.where((s) {
          if (_statusFilter != null && s.status != _statusFilter) return false;
          if (query.isEmpty) return true;
          return s.secId.contains(query) || s.name.toUpperCase().contains(query);
        }).toList();

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Hostel office',
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          '${widget.session.displayName} (${widget.session.loginId}) · ${allStudents.length} students',
                          style: const TextStyle(color: AppColors.muted, fontSize: 15),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 44),
                          ),
                          onPressed: () async {
                            final res = await showDialog<FestivalLeaveResult?>(
                              context: context,
                              builder: (_) => FestivalLeaveDialog(
                                allStudents: allStudents,
                                wardenService: widget.wardenService,
                              ),
                            );
                            if (res != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Festival leave granted to ${res.grantedCount} students (${res.skippedCount} skipped).',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.celebration_outlined),
                          label: const Text('Festival leave'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final count = await showDialog<int?>(
                              context: context,
                              builder: (_) => PromoteStudentsDialog(
                                allStudents: allStudents,
                                wardenService: widget.wardenService,
                              ),
                            );
                            if (count != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Promoted $count students to the next year.'),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.school_outlined),
                          label: const Text('Promote year'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _syncing ? null : () => _syncOverdue(silent: false),
                          icon: const Icon(Icons.sync),
                          label: const Text('Check overdue'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => GateConfigDialog(
                              wardenService: widget.wardenService,
                            ),
                          ),
                          icon: const Icon(Icons.location_on_outlined),
                          label: const Text('Gate location'),
                        ),
                      ],
                    ),
                  ],
                ),
                if (notEnteredTotal > 0) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: AppColors.blocked.withValues(alpha: 0.08),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppColors.blocked, width: 1.5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, color: AppColors.blocked),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '$notEnteredTotal student(s) have status "Not entered" (leave ended without return). Record a reason to clear.',
                              style: const TextStyle(
                                color: AppColors.blocked,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _statusFilter = LeaveStatus.notEntered;
                            }),
                            child: const Text('Show'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 760;
                    final cards = [
                      for (final status in LeaveStatus.values)
                        _StatusCountCard(
                          status: status,
                          count: counts[status] ?? 0,
                          selected: _statusFilter == status,
                          onTap: () => setState(() {
                            _statusFilter = _statusFilter == status ? null : status;
                          }),
                        ),
                    ];
                    if (!wide) {
                      return GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 2,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 2.1,
                        children: cards,
                      );
                    }
                    return Row(
                      children: [
                        for (var i = 0; i < cards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: cards[i]),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 320,
                      child: TextField(
                        controller: _searchController,
                        textCapitalization: TextCapitalization.characters,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Search by SEC ID or name',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: query.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('All years'),
                          selected: _yearFilter == null,
                          onSelected: (_) => setState(() => _yearFilter = null),
                        ),
                        for (final y in [1, 2, 3, 4])
                          ChoiceChip(
                            label: Text('Year $y'),
                            selected: _yearFilter == y,
                            onSelected: (_) => setState(() {
                              _yearFilter = _yearFilter == y ? null : y;
                            }),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Showing ${filtered.length} student(s)'
                  '${_statusFilter != null ? ' · ${_statusFilter!.label}' : ''}'
                  '${_yearFilter != null ? ' · Year $_yearFilter' : ''}',
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                if (filtered.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('No students match the current filters.'),
                      ),
                    ),
                  )
                else
                  Card(
                    child: ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final student = filtered[index];
                        final color = AppColors.forStatus(student.status);
                        return ListTile(
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (_) => StudentDetailDialog(
                              secId: student.secId,
                              directory: widget.directory,
                              wardenService: widget.wardenService,
                            ),
                          ),
                          title: Text(
                            '${student.secId} · ${student.name}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text('Year ${student.year}'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: color),
                                ),
                                child: Text(
                                  student.status.label,
                                  style: TextStyle(
                                    color: color,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.chevron_right),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StatusCountCard extends StatelessWidget {
  const _StatusCountCard({
    required this.status,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final LeaveStatus status;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forStatus(status);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.10) : AppColors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? color : AppColors.line,
            width: selected ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status.label,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '$count',
                style: TextStyle(
                  color: color,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
