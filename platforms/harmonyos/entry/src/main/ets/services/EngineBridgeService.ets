import zhuoNapi, { NativeCandidate, NativeKeyResult } from 'libzhuo_napi.so';
import { ImeConstants } from '../constants/ImeConstants';
import { CandidateItemModel, EngineKeyOutcome } from '../models/ImeModels';
import { Logger } from '../utils/Logger';

export class EngineBridgeService {
  private isInitialized: boolean = false;

  public init(dictPath: string, userDir: string): boolean {
    try {
      this.isInitialized = zhuoNapi.initEngine(dictPath, userDir);
      Logger.info(`Engine initialized: ${this.isInitialized}`);
      return this.isInitialized;
    } catch (err) {
      Logger.error(`Engine init failed: ${(err as Error).message}`);
      return false;
    }
  }

  public processKey(
    kind: number,
    keycode: number,
    unicode: number,
    modifiers: number
  ): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    const nowMs: number = Date.now();
    const tzMinutes: number = -new Date().getTimezoneOffset();
    const raw: NativeKeyResult = zhuoNapi.processKey(kind, keycode, unicode, modifiers, nowMs, tzMinutes);
    return this.mapOutcome(raw);
  }

  public selectCandidate(indexInPage: number): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.selectCandidate(indexInPage));
  }

  public selectCandidateAt(globalIndex: number): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.selectCandidateAt(globalIndex));
  }

  public suppressCandidateAt(globalIndex: number): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.suppressCandidateAt(globalIndex));
  }

  public peekCandidates(offset: number, limit: number): CandidateItemModel[] {
    if (!this.isInitialized) {
      return [];
    }
    const rawList: NativeCandidate[] = zhuoNapi.peekCandidates(offset, limit);
    return rawList.map((c: NativeCandidate, idx: number): CandidateItemModel => {
      const item: CandidateItemModel = {
        index: offset + idx,
        text: c.text,
        comment: c.comment
      };
      return item;
    });
  }

  public getT9Syllables(): string[] {
    if (!this.isInitialized) {
      return [];
    }
    return zhuoNapi.getT9Syllables();
  }

  public filterT9Syllable(syllable: string): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.filterT9Syllable(syllable));
  }

  public stepPage(forward: boolean): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.stepPage(forward));
  }

  public toggleInputMode(): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.toggleInputMode());
  }

  public toggleCharset(): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.toggleCharset());
  }

  public togglePunctuation(): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.togglePunctuation());
  }

  public setT9Mode(enabled: boolean): void {
    if (this.isInitialized) {
      zhuoNapi.setT9Mode(enabled);
    }
  }

  public loadHandwritingModel(modelPath: string): boolean {
    if (!this.isInitialized) {
      return false;
    }
    try {
      const ok: boolean = zhuoNapi.loadHandwritingModel(modelPath);
      Logger.info(`Handwriting model loaded: ${ok}`);
      return ok;
    } catch (err) {
      Logger.error(`Handwriting model load failed: ${(err as Error).message}`);
      return false;
    }
  }

  public recognizeHandwriting(xyPoints: number[], strokeLengths: number[]): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.recognizeHandwriting(xyPoints, strokeLengths));
  }

  public commitHandwritingCandidate(globalIndex: number): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.commitHandwritingCandidate(globalIndex));
  }

  public predictNext(contextText: string): EngineKeyOutcome {
    if (!this.isInitialized) {
      return this.emptyOutcome();
    }
    return this.mapOutcome(zhuoNapi.predictNext(contextText));
  }

  public resetSession(): void {
    if (this.isInitialized) {
      zhuoNapi.resetSession();
    }
  }

  public destroy(): void {
    if (this.isInitialized) {
      zhuoNapi.destroyEngine();
      this.isInitialized = false;
      Logger.info('Engine destroyed cleanly');
    }
  }

  private mapOutcome(raw: NativeKeyResult): EngineKeyOutcome {
    const candidates: CandidateItemModel[] = raw.candidates.map(
      (c: NativeCandidate, idx: number): CandidateItemModel => {
        const item: CandidateItemModel = {
          index: idx,
          text: c.text,
          comment: c.comment
        };
        return item;
      }
    );

    return {
      consumed: raw.consumed,
      hasCommit: raw.hasCommit,
      commitText: raw.commitText,
      preeditText: raw.preeditText,
      preeditCaretUtf16: raw.preeditCaretUtf16,
      candidates: candidates,
      highlightedIndex: raw.highlightedIndex,
      pageIndex: raw.pageIndex,
      totalPages: raw.totalPages,
      hasPrevPage: raw.hasPrevPage,
      hasNextPage: raw.hasNextPage,
      isChineseMode: raw.inputMode === ImeConstants.INPUT_MODE_CHINESE,
      isChinesePunct: raw.punctuationMode === 0,
      isTraditional: raw.charsetMode === 1,
      hudBadge: raw.hudBadge
    };
  }

  private emptyOutcome(): EngineKeyOutcome {
    return {
      consumed: false,
      hasCommit: false,
      commitText: '',
      preeditText: '',
      preeditCaretUtf16: 0,
      candidates: [],
      highlightedIndex: 0,
      pageIndex: 0,
      totalPages: 0,
      hasPrevPage: false,
      hasNextPage: false,
      isChineseMode: true,
      isChinesePunct: true,
      isTraditional: false,
      hudBadge: ''
    };
  }
}
