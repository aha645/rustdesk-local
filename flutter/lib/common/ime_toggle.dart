// [LOCAL] 한/영(IME) 전환 키 기능 - 로컬 커스텀 (업스트림 미반영)
//
// - 한/영 전환은 하단 보조키 바(KeyHelpTools)의 [한/영] 버튼으로만 한다.
//   설정한 키 / 키 조합(예: Hangul, Alt_R, ctrl+space)을 원격지로 보낸다.
// - 휴대폰 가상키보드의 한/영(언어 전환) 키 이벤트는 원격지로 보내지 않는다.
// - 휴대폰 한글 자판으로 입력한 글자는 두벌식 키 입력으로 바꿔 보내고,
//   원격지 IME(한글 모드)가 다시 조합한다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common.dart';
import '../models/input_model.dart';
import '../models/platform_model.dart';

/// 원격지로 보낼 키 조합. [key] 는 InputModel.inputKey() 이름(src/client.rs KEY_MAP).
class ImeToggleCombo {
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool command;
  final String key;

  const ImeToggleCombo(this.key,
      {this.ctrl = false,
      this.alt = false,
      this.shift = false,
      this.command = false});

  /// "Hangul", "Alt_R", "Super_R", "ctrl+space", "shift+space", "ctrl+shift"
  static ImeToggleCombo? parse(String text) {
    final parts = text
        .split('+')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;
    final key = ImeToggle.resolveKeyName(parts.removeLast());
    if (key == null) return null;
    var ctrl = false, alt = false, shift = false, command = false;
    for (final p in parts) {
      switch (p.toLowerCase()) {
        case 'ctrl':
        case 'control':
          ctrl = true;
          break;
        case 'alt':
          alt = true;
          break;
        case 'shift':
          shift = true;
          break;
        case 'win':
        case 'super':
        case 'meta':
        case 'cmd':
        case 'command':
          command = true;
          break;
        default:
          return null;
      }
    }
    return ImeToggleCombo(key,
        ctrl: ctrl, alt: alt, shift: shift, command: command);
  }
}

class ImeToggle {
  /// 진단 로그: flutter build apk --dart-define=IME_DEBUG=true 로 빌드한 경우만 켜짐.
  /// 입력한 글자가 logcat 에 남으므로 일반 빌드에서는 꺼져 있다.
  static const debug = bool.fromEnvironment('IME_DEBUG');

  static void log(String msg) {
    if (debug) debugPrint('[ime-dbg] $msg');
  }

  static void logKeyEvent(KeyEvent e) {
    if (!debug) return;
    log('KEYEVENT ${e.runtimeType} logical="${e.logicalKey.keyLabel}"'
        '(0x${e.logicalKey.keyId.toRadixString(16)}) '
        'physical=0x${e.physicalKey.usbHidUsage.toRadixString(16)} '
        'char=${e.character == null ? '-' : '"${e.character}"'}');
  }

  static const _kOptMode = 'ime-toggle-mode'; // list | text
  static const _kOptListKey = 'ime-toggle-list-key';
  static const _kOptTextKey = 'ime-toggle-text-key';

  /// 목록에서 고를 수 있는 키: 설정값 -> 표시 이름
  static const Map<String, String> listKeys = {
    'Hangul': '한/영 (Hangul)',
    'Alt_R': '오른쪽 Alt (Alt_R)',
    'Control_R': '오른쪽 Ctrl (Control_R)',
    'Super_R': '오른쪽 Win (Super_R)',
    'shift+space': 'Shift+Space',
    'ctrl+space': 'Ctrl+Space',
    'super+space': 'Win+Space',
    'Caps_Lock': 'Caps Lock',
  };

  /// 입력 가능한 키 이름(X keysym 또는 일반 이름, 대소문자 무시) -> RustDesk 키 이름.
  /// 레거시 키 프로토콜은 임의의 keysym 을 보낼 수 없어, 지원되는 키만 변환한다.
  static final Map<String, String> _keyNames = {
    'Hangul': 'VK_HANGUL',
    'Hangul_Hanja': 'VK_HANJA',
    'Alt_R': 'RAlt',
    'ISO_Level3_Shift': 'RAlt',
    'Alt_L': 'VK_MENU',
    'alt': 'VK_MENU',
    'Control_R': 'RControl',
    'Control_L': 'VK_CONTROL',
    'ctrl': 'VK_CONTROL',
    'control': 'VK_CONTROL',
    'Shift_R': 'RShift',
    'Shift_L': 'VK_SHIFT',
    'shift': 'VK_SHIFT',
    'Super_R': 'RWin',
    'Super_L': 'Meta',
    'super': 'Meta',
    'win': 'Meta',
    'space': 'VK_SPACE',
    'Caps_Lock': 'VK_CAPITAL',
    'capslock': 'VK_CAPITAL',
    'Menu': 'Apps',
    'Tab': 'VK_TAB',
    'Return': 'VK_RETURN',
    'enter': 'VK_RETURN',
    'Escape': 'VK_ESCAPE',
    'esc': 'VK_ESCAPE',
    'Scroll_Lock': 'VK_SCROLL',
    'Pause': 'VK_PAUSE',
    'Print': 'VK_SNAPSHOT',
    'Insert': 'VK_INSERT',
    for (var i = 1; i <= 12; i++) 'F$i': 'VK_F$i',
  };

  static String? resolveKeyName(String input) {
    final t = input.trim().toLowerCase();
    for (final e in _keyNames.entries) {
      if (e.key.toLowerCase() == t) return e.value;
    }
    for (final v in _keyNames.values) {
      if (v.toLowerCase() == t) return v;
    }
    return null;
  }

  static String _opt(String key) => bind.mainGetLocalOption(key: key);

  static bool get useText => _opt(_kOptMode) == 'text';

  static String get listKey {
    final v = _opt(_kOptListKey);
    return listKeys.containsKey(v) ? v : listKeys.keys.first;
  }

  static String get textKey => _opt(_kOptTextKey);

  /// 실제로 보낼 키: 선택한 방식(목록 / 직접 입력)의 값
  static String get keyText => useText ? textKey : listKey;

  static Future<void> _save(bool text, String listValue, String textValue) async {
    await bind.mainSetLocalOption(key: _kOptMode, value: text ? 'text' : 'list');
    await bind.mainSetLocalOption(key: _kOptListKey, value: listValue);
    await bind.mainSetLocalOption(key: _kOptTextKey, value: textValue.trim());
  }

  // sessionInputKey 는 FfiCallMode::Normal(스레드 풀)이라 연달아 호출하면 원격지 도착
  // 순서가 바뀔 수 있다. 이 기능이 보내는 키는 앞 호출이 끝난 뒤 다음을 보낸다.
  static Future<void> _queue = Future.value();

  static void enqueueKey(InputModel m, String name,
      {bool ctrl = false,
      bool alt = false,
      bool shift = false,
      bool command = false}) {
    if (!m.keyboardPerm || m.isViewOnly) return;
    final sessionId = gFFI.sessionId;
    Future<void> call(bool down, bool press) => bind.sessionInputKey(
          sessionId: sessionId,
          name: name,
          down: down,
          press: press,
          alt: alt,
          ctrl: ctrl,
          shift: shift,
          command: command,
        );
    // Linux 피제어측은 modifier 키의 press 를 "뗌"으로만 처리한다
    // (src/server/connection.rs is_press). modifier 는 누름/뗌을 따로 보낸다.
    final isModifier = _modifierKeys.contains(name);
    log('SEND key=$name${ctrl ? ' +ctrl' : ''}${alt ? ' +alt' : ''}${shift ? ' +shift' : ''}${command ? ' +win' : ''}');
    _queue = _queue
        .then((_) => isModifier
            ? call(true, false).then((_) => call(false, false))
            : call(false, true))
        .catchError((e) {
      debugPrint('[ime-toggle] sessionInputKey failed: $e');
    });
  }

  static const _modifierKeys = {
    'VK_SHIFT', 'VK_CONTROL', 'VK_MENU', 'Meta', //
    'RAlt', 'RShift', 'RControl', 'RWin',
  };

  static void enqueueString(InputModel m, String value) {
    if (!m.keyboardPerm || m.isViewOnly) return;
    final sessionId = gFFI.sessionId;
    _queue = _queue
        .then((_) => bind.sessionInputString(sessionId: sessionId, value: value))
        .catchError((e) {
      debugPrint('[ime-toggle] sessionInputString failed: $e');
    });
  }

  /// 설정된 키 / 키 조합을 원격지로 전송한다.
  static void send(InputModel m) {
    if (!m.keyboardPerm || m.isViewOnly) return;
    final text = keyText;
    final combo = ImeToggleCombo.parse(text);
    if (combo == null) {
      showToast('한/영 키 설정 오류: $text');
      return;
    }
    enqueueKey(m, combo.key,
        ctrl: combo.ctrl,
        alt: combo.alt,
        shift: combo.shift,
        command: combo.command);
    HangulKeyInput.reset();
    showToast('한/영 → $text', timeout: const Duration(milliseconds: 800));
  }

  static final Set<LogicalKeyboardKey> _toggleLogicalKeys = {
    LogicalKeyboardKey.groupNext, // Android KEYCODE_LANGUAGE_SWITCH(204)
    LogicalKeyboardKey.hangulMode,
    LogicalKeyboardKey.lang1, // HID Lang1 = 한/영
    LogicalKeyboardKey.kanjiMode, // Android KEYCODE_KANA(218)
    LogicalKeyboardKey.eisu, // Android KEYCODE_EISU(212)
  };

  /// InputModel.handleKeyEvent 에서 호출. 가상키보드/물리 키보드의 언어 전환 키는
  /// 원격지로 보내지 않고 버린다(한/영 전환은 보조키 바 버튼으로만).
  static bool handleKeyEvent(InputModel m, KeyEvent e) {
    return isMobile &&
        (_toggleLogicalKeys.contains(e.logicalKey) ||
            e.physicalKey == PhysicalKeyboardKey.lang1);
  }

  /// 설정창이 열려 있는 동안 원격 화면이 키보드 포커스를 가져가지 않게 한다.
  static bool dialogOpen = false;

  /// 가상키보드의 Backspace 는 키 이벤트로 오는 경우가 있는데(삼성 키보드 등), 이것을
  /// 원격지로 바로 보내면 휴대폰 입력창은 지워지지 않아 키보드가 아는 커서 위치와 실제
  /// 입력창이 어긋나고, 이후 입력에서 이전 내용이 통째로 다시 전송된다.
  /// 이 이벤트는 입력창이 처리하게 두고(ignored), 바뀐 내용은 HangulKeyInput 이 보낸다.
  static bool passToTextField(KeyEvent e) =>
      isAndroid &&
      e.logicalKey == LogicalKeyboardKey.backspace &&
      (e.physicalKey.usbHidUsage >> 20) != 0;

  static void showSettingsDialog() {
    var text = useText;
    var listValue = listKey;
    final input = TextEditingController(text: textKey);
    String? error;

    Future<bool> save(StateSetter setState) async {
      if (text && ImeToggleCombo.parse(input.text) == null) {
        setState(() => error = '지원하지 않는 키입니다 (예: Alt_R, ctrl+space)');
        return false;
      }
      await _save(text, listValue, input.text);
      setState(() => error = null);
      return true;
    }

    dialogOpen = true;
    gFFI.dialogManager.show((setState, close, context) {
      // 원격 화면 대화상자는 오버레이라 콤보박스 팝업이 가려지므로 목록을 바로 나열한다.
      Widget option(String value, String label) => RadioListTile<String>(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            value: value,
            groupValue: text ? null : listValue,
            title: Text(label),
            onChanged: (_) => setState(() {
              text = false;
              listValue = value;
              error = null;
            }),
          );
      return CustomAlertDialog(
        title: const Text('한/영 전환 키'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...listKeys.entries.map((e) => option(e.key, e.value)),
              RadioListTile<bool>(
                dense: true,
                visualDensity: VisualDensity.compact,
                contentPadding: EdgeInsets.zero,
                value: true,
                groupValue: text ? true : null,
                title: const Text('직접 입력 (조합은 + 로 연결)'),
                onChanged: (_) => setState(() => text = true),
              ),
              TextField(
                controller: input,
                enabled: text,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '예: Alt_R, Super_R, ctrl+space',
                  errorText: error,
                ),
              ),
            ],
          ),
        ),
        actions: [
          dialogButton('테스트 전송', isOutline: true, onPressed: () async {
            if (await save(setState)) send(gFFI.inputModel);
          }),
          dialogButton('OK', onPressed: () async {
            if (await save(setState)) close();
          }),
        ],
        onSubmit: () async {
          if (await save(setState)) close();
        },
        onCancel: close,
      );
    }, clickMaskDismiss: true, backDismiss: true).whenComplete(() {
      dialogOpen = false;
    });
  }
}

/// [LOCAL] 휴대폰 한글 자판 입력을 원격지 IME 용 두벌식 키 입력으로 변환한다.
///
/// 휴대폰에서 조합된 한글(예: '한')을 자모 키(g k s)로 바꿔 보내고, 원격지 IME 가
/// 다시 조합하게 한다. 원격지 한/영 상태는 사용자가 보조키 바 버튼으로 맞춘다.
class HangulKeyInput {
  static const _cho = [
    'r', 'R', 's', 'e', 'E', 'f', 'a', 'q', 'Q', 't', //
    'T', 'd', 'w', 'W', 'c', 'z', 'x', 'v', 'g',
  ];
  static const _jung = [
    'k', 'o', 'i', 'O', 'j', 'p', 'u', 'P', 'h', 'hk', 'ho', //
    'hl', 'y', 'n', 'nj', 'np', 'nl', 'b', 'm', 'ml', 'l',
  ];
  static const _jong = [
    '', 'r', 'R', 'rt', 's', 'sw', 'sg', 'e', 'f', 'fr', 'fa', 'fq', 'ft', //
    'fx', 'fv', 'fg', 'a', 'q', 'qt', 't', 'T', 'd', 'w', 'c', 'z', 'x', 'v', 'g',
  ];
  // 호환 자모 U+3131..U+3163
  static const _compat = [
    'r', 'R', 'rt', 's', 'sw', 'sg', 'e', 'E', 'f', 'fr', 'fa', 'fq', 'ft', //
    'fx', 'fv', 'fg', 'a', 'q', 'Q', 'qt', 't', 'T', 'd', 'w', 'W', 'c', 'z',
    'x', 'v', 'g', 'k', 'o', 'i', 'O', 'j', 'p', 'u', 'P', 'h', 'hk', 'ho',
    'hl', 'y', 'n', 'nj', 'np', 'nl', 'b', 'm', 'ml', 'l',
  ];

  /// 원격지 IME 가 마지막 글자를 아직 조합 중이라고 보는지
  static bool _composing = false;

  static void reset() => _composing = false;

  static bool isKorean(int c) =>
      (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0x3131 && c <= 0x3163);

  static String keysOf(int c) {
    if (c >= 0xAC00 && c <= 0xD7A3) {
      final s = c - 0xAC00;
      return _cho[s ~/ 588] + _jung[(s % 588) ~/ 28] + _jong[s % 28];
    }
    if (c >= 0x3131 && c <= 0x3163) return _compat[c - 0x3131];
    return '';
  }

  static void _back(InputModel m, int n) {
    for (var i = 0; i < n; i++) {
      ImeToggle.enqueueKey(m, 'VK_BACK');
    }
  }

  static void _keys(InputModel m, String keys) {
    for (final k in keys.split('')) {
      ImeToggle.enqueueKey(m, k);
    }
  }

  static void _sendChar(InputModel m, int c) {
    if (isKorean(c)) {
      _keys(m, keysOf(c));
      _composing = true;
      return;
    }
    _composing = false;
    final s = String.fromCharCode(c);
    if (s == '\n') {
      ImeToggle.enqueueKey(m, 'VK_RETURN');
    } else if (s == ' ') {
      ImeToggle.enqueueKey(m, 'VK_SPACE');
    } else if (c < 0x80) {
      ImeToggle.enqueueKey(m, s);
    } else {
      ImeToggle.enqueueString(m, s);
    }
  }

  /// 소프트 키보드 텍스트 변경을 처리했으면 true. false 면 기존 경로가 처리한다.
  /// 변환이 켜져 있으면 모든 변경을 여기서 처리한다(같은 큐로 보내 순서를 보장).
  static bool handle(InputModel m, String oldValue, String newValue) {
    if (!isAndroid || oldValue.isEmpty) return false;
    final o = oldValue.runes.toList();
    final n = newValue.runes.toList();
    var p = 0;
    while (p < o.length && p < n.length && o[p] == n[p]) {
      p++;
    }
    final removed = o.sublist(p);
    final added = n.sublist(p);
    if (removed.isEmpty && added.isEmpty) return false;
    ImeToggle.log('TEXT -"${String.fromCharCodes(removed)}" '
        '+"${String.fromCharCodes(added)}" composing=$_composing '
        'tail="${String.fromCharCodes(n.sublist(n.length > 8 ? n.length - 8 : 0))}"');

    var i = 0;
    if (_composing &&
        removed.length == 1 &&
        isKorean(removed[0]) &&
        added.isNotEmpty &&
        isKorean(added[0])) {
      // 조합 중인 마지막 글자가 바뀜: 바뀐 자모 키만 보낸다. ('한' -> '하나' 이면 'k')
      var run = 0;
      while (run < added.length && isKorean(added[run])) {
        run++;
      }
      final oldKeys = keysOf(removed[0]);
      final newKeys = added.sublist(0, run).map(keysOf).join();
      var k = 0;
      while (k < oldKeys.length &&
          k < newKeys.length &&
          oldKeys[k] == newKeys[k]) {
        k++;
      }
      _back(m, oldKeys.length - k);
      _keys(m, newKeys.substring(k));
      _composing = true;
      i = run;
    } else if (removed.isNotEmpty) {
      for (var j = removed.length - 1; j >= 0; j--) {
        final c = removed[j];
        // 조합 중인 글자는 원격지 IME 가 자모 단위로 지운다.
        if (_composing && j == removed.length - 1 && isKorean(c)) {
          _back(m, keysOf(c).length);
        } else {
          _back(m, 1);
        }
      }
      _composing = false;
    }
    for (; i < added.length; i++) {
      _sendChar(m, added[i]);
    }
    return true;
  }
}
