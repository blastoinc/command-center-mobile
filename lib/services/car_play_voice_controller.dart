import '../l10n/app_localizations.dart';
import '../l10n/labels.dart';
import '../models/control.dart';
import 'control_plane_client.dart';

enum CarPlayTrigger { brief, talk, urgent }

class CarPlayVoiceController {
  final ControlPlaneClient client;
  final Future<void> Function(String) speak;
  final Future<String> Function() listen;
  final AppLocalizations t;
  CarPlayVoiceController(this.client, this.t, this.speak, this.listen);

  Future<Json> post(String path, Json body) =>
      client.call(path, body: body, surface: 'carplay');

  Future<void> respond(Json result) async {
    final Json? challenge = result['confirmation'];
    if (result['parked'] == true) return speak(t.parked);
    if (challenge == null) return speak(result['spoken'] ?? result['text'] ?? t.saved);
    // The server always parks tier 2. Reject unexpected high-impact challenges.
    if (challenge['tier'] != SafetyTier.operational.index || challenge['spoken'] != true) {
      return speak(t.invalid);
    }
    final impact = challenge['impact'];
    await speak('${t.label(impact['action'])} ${impact['name']}. ${t.confirmVoice}');
    final answer = (await listen()).trim().toLowerCase();
    if (answer == t.confirm.toLowerCase() || answer == 'yes' || answer == 'sí') {
      await respond(await post('/confirm', {'id': challenge['id'], 'spoken': true}));
    }
  }

  Future<void> trigger(CarPlayTrigger trigger, List<AttentionItem> items) async {
    await speak(t.listening);
    if (trigger == CarPlayTrigger.urgent) {
      if (items.isEmpty) return speak(t.clear);
      return read(items.first);
    }
    final prompt = trigger == CarPlayTrigger.brief ? t.brief : await listen();
    await respond(await post('/chief-of-staff/turn', {'prompt': prompt, 'voice': true}));
  }

  Future<void> read(AttentionItem item) async {
    await speak('${item.title}. ${t.label(item.severity)}. ${t.desk}?');
    final answer = (await listen()).trim();
    if ([t.desk.toLowerCase(), 'yes', 'sí'].contains(answer.toLowerCase())) {
      await post('/handoff/desk', {'id': item.id});
      return speak(t.saved);
    }
    if (answer.isNotEmpty) {
      await respond(await post('/chief-of-staff/turn', {'prompt': '${item.title}. $answer', 'voice': true}));
    }
  }
}
