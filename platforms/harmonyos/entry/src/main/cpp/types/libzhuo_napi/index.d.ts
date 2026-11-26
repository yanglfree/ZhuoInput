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
export const setT9Mode: (enabled: boolean) => void;
export const destroyEngine: () => void;
