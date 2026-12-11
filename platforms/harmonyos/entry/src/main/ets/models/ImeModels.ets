export interface CandidateItemModel {
  index: number;
  text: string;
  comment: string;
}

export interface EngineKeyOutcome {
  consumed: boolean;
  hasCommit: boolean;
  commitText: string;
  preeditText: string;
  preeditCaretUtf16: number;
  candidates: CandidateItemModel[];
  highlightedIndex: number;
  pageIndex: number;
  totalPages: number;
  hasPrevPage: boolean;
  hasNextPage: boolean;
  isChineseMode: boolean;
  isChinesePunct: boolean;
  isTraditional: boolean;
  hudBadge: string;
}

export enum SoftKeyboardLayout {
  QWERTY = 0,
  T9 = 1,
  HANDWRITING = 2
}

export enum KeyboardPanelMode {
  LETTERS = 0,
  EXPANDED = 1,
  QUICK_MENU = 2,
  EMOJI = 3,
  LAYOUT_PICKER = 4,
  VOICE = 5,
  SYMBOLS = 6
}

export enum VoiceStatusKind {
  IDLE = 0,
  LISTENING = 1,
  UNAVAILABLE = 2
}

export interface StrokePoint {
  x: number;
  y: number;
}

export enum ArrowKeysMode {
  CANDIDATE_HIGHLIGHT = 'candidate_highlight',
  PREEDIT_CARET = 'preedit_caret'
}

export interface KeyboardUiState {
  preeditText: string;
  candidates: CandidateItemModel[];
  highlightedIndex: number;
  hasPrevPage: boolean;
  hasNextPage: boolean;
  isChineseMode: boolean;
  isChinesePunct: boolean;
  isTraditional: boolean;
  isDictReady: boolean;
  layoutMode: SoftKeyboardLayout;
  panelMode: KeyboardPanelMode;
  t9Syllables: string[];
  activeT9Syllable: string;
  expandedCandidates: CandidateItemModel[];
  isExpandedSingleCharOnly: boolean;
  canFilterSingleChar: boolean;
  isVoiceListening: boolean;
  voiceStatusKind: VoiceStatusKind;
  voiceTranscript: string;
  hudBadge: string;
}
