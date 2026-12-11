export class ImeConstants {
  public static readonly LOG_DOMAIN: number = 0x4E52;
  public static readonly LOG_TAG: string = 'ZhuoInputIME';
  public static readonly DICT_FILENAME: string = 'system.zdict';
  public static readonly HANDWRITING_FILENAME: string = 'handwriting.zhand';
  public static readonly STORAGE_KEY_VIEW_MODEL: string = 'zhuoKeyboardViewModel';
  public static readonly ROUTE_SOFT_KEYBOARD: string = 'pages/SoftKeyboardPage';
  public static readonly DEFAULT_KEYBOARD_HEIGHT_VP: number = 276;
  public static readonly CANDIDATE_BAR_HEIGHT_VP: number = 46;
  public static readonly EXPANDED_DECK_HEIGHT_VP: number = 224;
  public static readonly NORMAL_DECK_HEIGHT_VP: number = 176;
  public static readonly KEY_EVENT_DOWN: number = 0;
  public static readonly KEY_EVENT_UP: number = 1;
  public static readonly INPUT_MODE_CHINESE: number = 0;
  public static readonly KEYCODE_A: number = 2017;
  public static readonly KEYCODE_Z: number = 2042;
  public static readonly KEYCODE_SPACE: number = 2050;
  public static readonly KEYCODE_ENTER: number = 2054;
  public static readonly KEYCODE_BACKSPACE: number = 2055;
  public static readonly KEYCODE_ESCAPE: number = 2070;
  public static readonly MAX_EXPANDED_PEEK: number = 256;
  public static readonly QWERTY_ROWS: string[][] = [
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm']
  ];
  public static readonly T9_KEYS: T9KeyDef[] = [
    { digit: '1', letters: '\'' },
    { digit: '2', letters: 'ABC' },
    { digit: '3', letters: 'DEF' },
    { digit: '4', letters: 'GHI' },
    { digit: '5', letters: 'JKL' },
    { digit: '6', letters: 'MNO' },
    { digit: '7', letters: 'PQRS' },
    { digit: '8', letters: 'TUV' },
    { digit: '9', letters: 'WXYZ' }
  ];
  public static readonly COMMON_EMOJIS: string[] = [
    '😂', '🤣', '😊', '😍', '😘', '😭', '😅',
    '🙏', '👍', '👌', '👏', '❤️', '🔥', '🎉',
    '🤔', '😎', '🥳', '😴', '🥺', '😤', '🤝',
    '😀', '😉', '😇', '🥰', '😋', '😜', '🤗'
  ];
  public static readonly COMMON_SYMBOLS: string[] = [
    '，', '。', '？', '！', '、', '：', '；', '“',
    '”', '（', '）', '【', '】', '《', '》', '……',
    '—', '～', '@', '#', '%', '+', '-', '=',
    '/', '_', '.', ',', ':', '?', '!', '*'
  ];
}

export interface T9KeyDef {
  digit: string;
  letters: string;
}
