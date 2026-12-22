import 'app_localizations.dart';

extension StatusLabels on AppLocalizations {
  String label(String key) => switch (key) {
    'active' => active,
    'paused' => paused,
    'error' => error,
    'blocked' => blocked,
    'needs_approval' => needsApproval,
    'idle' => idle,
    'hard_drift' => hardDrift,
    'soft_drift' => softDrift,
    'compliant' => compliant,
    'stale' => stale,
    'parked' => parked,
    'inspect' => inspect,
    'direct' => direct,
    'redirect' => redirect,
    'resolve' => resolve,
    'create' => create,
    'edit' => edit,
    'pause' => pause,
    'resume' => resume,
    'critical' => critical,
    'warn' => warn,
    'info' => info,
    'vibe' => vibe,
    'pulse' => pulse,
    'bots' => bots,
    _ => key,
  };
}
