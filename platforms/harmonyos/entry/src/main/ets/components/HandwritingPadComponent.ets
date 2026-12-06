import { ImeTheme } from '../constants/ImeTheme';
import { StrokePoint } from '../models/ImeModels';

@Component
export struct HandwritingPadComponent {
  @Prop hasCandidates: boolean = false;
  public onRecognize: (xyPoints: number[], strokeLengths: number[]) => void = (): void => {};
  public onAutoCommitTop: () => void = (): void => {};
  public onClear: () => void = (): void => {};
  public onInsertPunct: (punct: string) => void = (): void => {};
  public onBackspace: () => void = (): void => {};

  private readonly renderSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderSettings);
  private readonly punctList: string[] = ['，', '。', '？', '！'];

  private strokes: StrokePoint[][] = [];
  private activeStroke: StrokePoint[] = [];
  private isFadedOverlay: boolean = false;
  private hasStrokes: boolean = false;
  private fadeTimerId: number = -1;
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private isTrackingTouch: boolean = false;

  aboutToDisappear(): void {
    this.cancelFadeTimer();
  }

  build() {
    Row({ space: 6 }) {
      Column({ space: 4 }) {
        ForEach(
          this.punctList,
          (punct: string) => {
            Button(punct)
              .width('100%')
              .layoutWeight(1)
              .fontSize(15)
              .backgroundColor(ImeTheme.BG_ACTION_KEY)
              .fontColor(ImeTheme.TEXT_PRIMARY)
              .borderRadius(8)
              .onClick((): void => {
                this.onInsertPunct(punct);
              })
          },
          (punct: string): string => punct
        )
      }
      .width(44)
      .height('100%')

      Stack({ alignContent: Alignment.Center }) {
        if (!this.hasStrokes) {
          Text($r('app.string.handwriting_hint'))
            .fontSize(14)
            .fontColor(ImeTheme.TEXT_HINT)
        }

        Canvas(this.canvasCtx)
          .width('100%')
          .height('100%')
          .onReady((): void => {
            this.canvasWidth = this.canvasCtx.width;
            this.canvasHeight = this.canvasCtx.height;
            this.redrawCanvas();
          })
          .onAreaChange((_oldArea: Area, newArea: Area): void => {
            const w: number = Number(newArea.width);
            const h: number = Number(newArea.height);
            if (w > 0 && h > 0) {
              this.canvasWidth = w;
              this.canvasHeight = h;
              this.redrawCanvas();
            }
          })
          .onTouch((event: TouchEvent): void => {
            this.handleTouch(event);
          })
      }
      .layoutWeight(1)
      .height('100%')
      .backgroundColor(ImeTheme.BG_KEY)
      .borderRadius(10)

      Column({ space: 6 }) {
        Button($r('app.string.key_undo'))
          .width('100%')
          .layoutWeight(1)
          .fontSize(13)
          .backgroundColor(ImeTheme.BG_ACTION_KEY)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .borderRadius(8)
          .onClick((): void => {
            this.handleUndoStroke();
          })

        Button($r('app.string.key_clear'))
          .width('100%')
          .layoutWeight(1)
          .fontSize(13)
          .backgroundColor(ImeTheme.BG_ACTION_KEY)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .borderRadius(8)
          .onClick((): void => {
            this.handleClearAll();
          })

        Button($r('app.string.key_backspace'))
          .width('100%')
          .layoutWeight(1)
          .fontSize(13)
          .backgroundColor(ImeTheme.BG_ACTION_KEY)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .borderRadius(8)
          .onClick((): void => {
            this.onBackspace();
          })
      }
      .width(56)
      .height('100%')
    }
    .width('100%')
    .height(172)
    .padding({ left: 8, right: 8 })
  }

  private handleTouch(event: TouchEvent): void {
    if (event.touches.length === 0) {
      return;
    }
    const touch: TouchObject = event.touches[0];
    const x: number = touch.x;
    const y: number = touch.y;

    if (event.type === TouchType.Down) {
      this.cancelFadeTimer();
      if (this.isFadedOverlay) {
        if (this.hasCandidates) {
          this.onAutoCommitTop();
        }
        this.strokes = [];
        this.isFadedOverlay = false;
      }
      this.isTrackingTouch = true;
      this.activeStroke = [{ x: x, y: y }];
      this.hasStrokes = true;
      this.redrawCanvas();
    } else if (event.type === TouchType.Move && this.isTrackingTouch) {
      const len: number = this.activeStroke.length;
      if (len === 0) {
        this.activeStroke.push({ x: x, y: y });
      } else {
        const prev: StrokePoint = this.activeStroke[len - 1];
        const dx: number = x - prev.x;
        const dy: number = y - prev.y;
        if (dx * dx + dy * dy >= 4) {
          this.activeStroke.push({ x: x, y: y });
          this.redrawCanvas();
        }
      }
    } else if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.isTrackingTouch) {
      this.isTrackingTouch = false;
      if (this.activeStroke.length > 0) {
        this.strokes.push(this.activeStroke);
        this.activeStroke = [];
      }
      this.redrawCanvas();
      this.emitRecognize();
      this.scheduleOverlayFade();
    }
  }

  private handleUndoStroke(): void {
    this.cancelFadeTimer();
    this.isFadedOverlay = false;
    if (this.strokes.length > 0) {
      this.strokes.pop();
      this.hasStrokes = this.strokes.length > 0;
      this.redrawCanvas();
      if (this.strokes.length > 0) {
        this.emitRecognize();
        this.scheduleOverlayFade();
      } else {
        this.onClear();
      }
    } else {
      this.onBackspace();
    }
  }

  private handleClearAll(): void {
    this.cancelFadeTimer();
    this.strokes = [];
    this.activeStroke = [];
    this.isFadedOverlay = false;
    this.hasStrokes = false;
    this.redrawCanvas();
    this.onClear();
  }

  private emitRecognize(): void {
    const xyPoints: number[] = [];
    const strokeLengths: number[] = [];
    for (let i: number = 0; i < this.strokes.length; i++) {
      const stroke: StrokePoint[] = this.strokes[i];
      strokeLengths.push(stroke.length);
      for (let j: number = 0; j < stroke.length; j++) {
        xyPoints.push(stroke[j].x);
        xyPoints.push(stroke[j].y);
      }
    }
    if (strokeLengths.length > 0) {
      this.onRecognize(xyPoints, strokeLengths);
    }
  }

  private scheduleOverlayFade(): void {
    this.cancelFadeTimer();
    if (this.strokes.length === 0) {
      return;
    }
    this.fadeTimerId = setTimeout((): void => {
      this.fadeTimerId = -1;
      this.isFadedOverlay = true;
      this.redrawCanvas();
    }, 950);
  }

  private cancelFadeTimer(): void {
    if (this.fadeTimerId >= 0) {
      clearTimeout(this.fadeTimerId);
      this.fadeTimerId = -1;
    }
  }

  private redrawCanvas(): void {
    const w: number = this.canvasWidth;
    const h: number = this.canvasHeight;
    if (w <= 0 || h <= 0) {
      return;
    }

    this.canvasCtx.clearRect(0, 0, w, h);

    // Draw dashed Mi-zi-ge guide grid.
    this.canvasCtx.save();
    this.canvasCtx.strokeStyle = '#1F000000';
    this.canvasCtx.lineWidth = 1;
    this.canvasCtx.setLineDash([4, 4]);
    this.canvasCtx.beginPath();
    this.canvasCtx.moveTo(w / 2, 0);
    this.canvasCtx.lineTo(w / 2, h);
    this.canvasCtx.moveTo(0, h / 2);
    this.canvasCtx.lineTo(w, h / 2);
    this.canvasCtx.moveTo(0, 0);
    this.canvasCtx.lineTo(w, h);
    this.canvasCtx.moveTo(w, 0);
    this.canvasCtx.lineTo(0, h);
    this.canvasCtx.stroke();
    this.canvasCtx.restore();

    // Draw ink strokes with quadratic smoothing.
    this.canvasCtx.save();
    this.canvasCtx.setLineDash([]);
    this.canvasCtx.strokeStyle = this.isFadedOverlay ? '#592563EB' : ImeTheme.TEXT_PRIMARY;
    this.canvasCtx.lineWidth = 5;
    this.canvasCtx.lineCap = 'round';
    this.canvasCtx.lineJoin = 'round';

    for (let i: number = 0; i < this.strokes.length; i++) {
      this.drawStrokePath(this.strokes[i]);
    }
    if (this.activeStroke.length > 0) {
      this.drawStrokePath(this.activeStroke);
    }
    this.canvasCtx.restore();
  }

  private drawStrokePath(stroke: StrokePoint[]): void {
    if (stroke.length === 0) {
      return;
    }
    this.canvasCtx.beginPath();
    const first: StrokePoint = stroke[0];
    this.canvasCtx.moveTo(first.x, first.y);
    if (stroke.length === 1) {
      this.canvasCtx.lineTo(first.x + 0.5, first.y + 0.5);
    } else {
      for (let i: number = 1; i < stroke.length - 1; i++) {
        const curr: StrokePoint = stroke[i];
        const next: StrokePoint = stroke[i + 1];
        const midX: number = (curr.x + next.x) / 2;
        const midY: number = (curr.y + next.y) / 2;
        this.canvasCtx.quadraticCurveTo(curr.x, curr.y, midX, midY);
      }
      const last: StrokePoint = stroke[stroke.length - 1];
      this.canvasCtx.lineTo(last.x, last.y);
    }
    this.canvasCtx.stroke();
  }
}
