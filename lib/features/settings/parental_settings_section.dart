import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';

/// Section Réglages du contrôle parental : activation par PIN à 4 chiffres,
/// masquage instantané du contenu adulte dans toute l'app.
class ParentalSettingsSection extends ConsumerWidget {
  const ParentalSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(parentalProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Contrôle parental',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: Icon(
              enabled ? Icons.lock : Icons.lock_open,
              color: enabled ? Colors.amberAccent : null,
            ),
            title: Text(enabled
                ? 'Actif — contenu adulte masqué'
                : 'Masquer le contenu adulte'),
            subtitle: Text(
              enabled
                  ? 'Les catégories adultes sont cachées partout dans l\'app.'
                  : 'Protégé par un code PIN à 4 chiffres que vous choisissez.',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: FilledButton.tonal(
              onPressed: () => enabled
                  ? _askPinToDisable(context, ref)
                  : _askNewPin(context, ref),
              child: Text(enabled ? 'Désactiver' : 'Activer'),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _askNewPin(BuildContext context, WidgetRef ref) async {
    final first = await _pinDialog(
      context,
      title: 'Choisir un code PIN',
      hint: '4 chiffres — il servira à désactiver le verrou',
    );
    if (first == null) return;
    if (first.length != 4) {
      _toast(context, 'Le code doit faire exactement 4 chiffres.');
      return;
    }
    if (!context.mounted) return;
    final second = await _pinDialog(
      context,
      title: 'Confirmer le code PIN',
      hint: 'Saisissez-le une seconde fois',
    );
    if (second == null) return;
    if (second != first) {
      _toast(context, 'Les deux codes ne correspondent pas.');
      return;
    }
    await ref.read(parentalProvider.notifier).enable(first);
    if (context.mounted) {
      _toast(context, 'Contrôle parental activé — contenu adulte masqué.');
    }
  }

  Future<void> _askPinToDisable(BuildContext context, WidgetRef ref) async {
    final pin = await _pinDialog(
      context,
      title: 'Désactiver le contrôle parental',
      hint: 'Saisissez votre code PIN',
    );
    if (pin == null) return;
    final ok = await ref.read(parentalProvider.notifier).disable(pin);
    if (!context.mounted) return;
    _toast(context,
        ok ? 'Contrôle parental désactivé.' : 'Code incorrect — rien n\'a changé.');
  }

  Future<String?> _pinDialog(BuildContext context,
      {required String title, required String hint}) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(hint, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                counterText: '',
                hintText: '••••',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Valider'),
          ),
        ],
      ),
    );
  }

  void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }
}
