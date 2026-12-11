export interface NativeCandidate {
  text: string;
  comment: string;
}

export interface NativeKeyResult {
  consumed: boolean;
  hasCommit: boolean;
  commitText: string;
  preeditText: string;
  preeditCaretUtf16: number;
  candidates: NativeCandidate[];
  highlightedIndex: number;
  pageIndex: number;
  totalPages: number;
  hasPrevPage: boolean;
  hasNextPage: boolean;
  inputMode: number;
  punctuationMode: number;
  charsetMode: number;
  hudBadge: string;
}

export const initEngine: (dictPath: string, userDir: string) => boolean;
export const processKey: (
  kind: number,
  keycode: number,
  unicode: number,
  modifiers: number,
  timestampMs: number,
  tzOffsetMinutes: number
) => NativeKeyResult;
export const selectCandidate: (indexInPage: number) => NativeKeyResult;
export const stepPage: (forward: boolean) => NativeKeyResult;
export const toggleInputMode: () => NativeKeyResult;
export const toggleCharset: () => NativeKeyResult;
export const togglePunctuation: () => NativeKeyResult;
export const peekCandidates: (offset: number, limit: number) => NativeCandidate[];
export const selectCandidateAt: (globalIndex: number) => NativeKeyResult;
export const suppressCandidateAt: (globalIndex: number) => NativeKeyResult;
export const getT9Syllables: () => string[];
export const filterT9Syllable: (syllable: string) => NativeKeyResult;
export const setT9Mode: (enabled: boolean) => void;
export const destroyEngine: () => void;
export const loadHandwritingModel: (modelPath: string) => boolean;
export const recognizeHandwriting: (xyPoints: number[], strokeLengths: number[]) => NativeKeyResult;
export const commitHandwritingCandidate: (globalIndex: number) => NativeKeyResult;
export const predictNext: (contextText: string) => NativeKeyResult;
export const resetSession: () => void;
