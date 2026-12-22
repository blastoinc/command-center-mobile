import '../models/control.dart';
import 'car_play_voice_controller.dart';

class CarPlayTemplateController {
  final CarPlayVoiceController voice;
  final List<AttentionItem> queue;
  CarPlayTemplateController(this.voice, List<AttentionItem> items)
      : queue = items.take(3).toList();

  List<String> get labels => [voice.t.brief, voice.t.voice, voice.t.urgent];
  Future<void> activate(int index) =>
      voice.trigger(CarPlayTrigger.values[index], queue);
}
