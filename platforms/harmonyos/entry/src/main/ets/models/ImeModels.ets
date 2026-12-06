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
  isDictReady: boolean;
  layoutMode: SoftKeyboardLayout;
  hudBadge: string;
}
