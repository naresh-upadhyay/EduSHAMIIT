import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('AudioContext')
external JSFunction? get _audioContextCtor;

@JS('webkitAudioContext')
external JSFunction? get _webkitAudioContextCtor;

void playAlertChimeImpl() {
  try {
    final ctor = _audioContextCtor ?? _webkitAudioContextCtor;
    if (ctor == null) return;
    final ctx = ctor.callAsConstructor<JSObject>();
    final now = (ctx.getProperty<JSNumber>('currentTime'.toJS)).toDartDouble;
    final osc = ctx.callMethod<JSObject>('createOscillator'.toJS);
    final gain = ctx.callMethod<JSObject>('createGain'.toJS);
    osc.setProperty('type'.toJS, 'sine'.toJS);
    final freq = osc.getProperty<JSObject>('frequency'.toJS);
    freq.callMethod('setValueAtTime'.toJS, 880.toJS, now.toJS);
    freq.callMethod('setValueAtTime'.toJS, 1174.66.toJS, (now + 0.08).toJS);
    final gainParam = gain.getProperty<JSObject>('gain'.toJS);
    gainParam.callMethod('setValueAtTime'.toJS, 0.001.toJS, now.toJS);
    gainParam.callMethod('exponentialRampToValueAtTime'.toJS, 0.06.toJS, (now + 0.02).toJS);
    gainParam.callMethod('exponentialRampToValueAtTime'.toJS, 0.001.toJS, (now + 0.22).toJS);
    osc.callMethod('connect'.toJS, gain);
    gain.callMethod('connect'.toJS, ctx.getProperty<JSAny>('destination'.toJS));
    osc.callMethod('start'.toJS, now.toJS);
    osc.callMethod('stop'.toJS, (now + 0.23).toJS);
  } catch (_) {}
}
