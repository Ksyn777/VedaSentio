import 'package:flutter/material.dart';
import '../theme/veda_theme.dart';

import '../models/session_data.dart';

class AccountScreen extends StatelessWidget {
  const AccountScreen({
    required this.session,
    required this.onLogout,
    super.key,
  });

  final SessionData session;
  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) {
    Widget panel(Widget child) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: VedaColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: VedaColors.border)),
      child: child,
    );
    final profile = panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Container(width: 44, height: 44, decoration: BoxDecoration(
          color: VedaColors.primarySoft, borderRadius: BorderRadius.circular(9)),
          child: const Icon(Icons.person_outline_rounded, color: VedaColors.primary)),
        const SizedBox(width: 12),
        Expanded(child: Text(session.user.displayName,
          style: Theme.of(context).textTheme.titleLarge)),
      ]),
      const Divider(height: 24),
      _AccountInfoRow(icon: Icons.mail_outline_rounded, label: 'E-mail',
        value: session.user.email),
      if (session.user.phone.isNotEmpty)
        _AccountInfoRow(icon: Icons.phone_outlined, label: 'Telefon',
          value: session.user.phone),
    ]));
    final homes = panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Przypisane gospodarstwa', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      Text('Liczba gospodarstw: ${session.homes.length}',
        style: const TextStyle(color: VedaColors.secondary)),
      for (final home in session.homes) ...[
        const Divider(height: 16),
        _AccountInfoRow(icon: Icons.home_outlined,
          label: switch (home.role) {
            'owner' => 'Właściciel', 'caregiver' => 'Opiekun',
            'viewer' => 'Obserwator', _ => home.role,
          },
          value: home.name),
      ],
    ]));
    final access = panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Bezpieczeństwo i dostęp', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      const _AccountCard(icon: Icons.shield_outlined, title: 'Sesja zabezpieczona',
        subtitle: 'Token logowania jest przechowywany w bezpiecznym magazynie systemowym urządzenia.'),
      const Divider(height: 16),
      const _AccountCard(icon: Icons.notifications_active_outlined, title: 'Powiadomienia alarmowe',
        subtitle: 'Krytyczne alarmy i ostrzeżenia mogą być wysyłane na to urządzenie.'),
      const Divider(height: 16),
      const _AccountCard(icon: Icons.info_outline, title: 'VedaSentio',
        subtitle: 'System wspomagający opiekę. Nie zastępuje profesjonalnego systemu alarmowego.'),

    ]));
    return SafeArea(child: ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text('Konto', style: Theme.of(context).textTheme.headlineMedium),
      OutlinedButton.icon(
        onPressed: () async { await onLogout(); },
        icon: const Icon(Icons.logout_rounded),
        label: const Text('Wyloguj się'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))),
      ),
          ],
        ),
        const SizedBox(height: 4),
        const Text('Dane opiekuna i informacje o dostępie.',
          style: TextStyle(color: VedaColors.secondary)),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, constraints) {
          final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [profile, const SizedBox(height: 12), homes]);
          if (constraints.maxWidth >= 740 && MediaQuery.textScalerOf(context).scale(14) <= 17) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: left), const SizedBox(width: 12), Expanded(child: access),
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 12), access]);
        }),
      ],
    ));
  }
}

class _AccountInfoRow extends StatelessWidget {
  const _AccountInfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: VedaColors.surface,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: VedaColors.primary,
            size: 21,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: VedaColors.secondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    color: VedaColors.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              color: VedaColors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: VedaColors.primary,
              size: 22,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: VedaColors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: VedaColors.secondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
