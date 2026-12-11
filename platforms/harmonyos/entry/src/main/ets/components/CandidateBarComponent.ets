import { ImeConstants } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import { CandidateItemModel, KeyboardPanelMode } from '../models/ImeModels';

@Component
export struct CandidateBarComponent {
  @Prop candidates: CandidateItemModel[] = [];
  @Prop highlightedIndex: number = 0;
  @Prop preeditText: string = '';
  @Prop isTraditional: boolean = false;
  @Prop panelMode: KeyboardPanelMode = KeyboardPanelMode.LETTERS;
  @Prop isDictReady: boolean = true;
  public onSelectCandidate: (indexInPage: number) => void = (): void => {};
  public onToggleExpand: () => void = (): void => {};
  public onOpenQuickMenu: () => void = (): void => {};
  public onOpenEmoji: () => void = (): void => {};
  public onOpenLayoutPicker: () => void = (): void => {};
  public onOpenVoice: () => void = (): void => {};
  public onToggleCharset: () => void = (): void => {};
  public onHideKeyboard: () => void = (): void => {};

  build() {
    Column() {
      if (this.preeditText.length > 0) {
        Text(this.preeditText)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          .width('100%')
          .textAlign(TextAlign.Start)
          .border({ width: { bottom: 0.5 }, color: ImeTheme.BORDER_HAIRLINE })
      }

      if (this.panelMode !== KeyboardPanelMode.EXPANDED) {
        if (this.preeditText.length > 0 || this.candidates.length > 0) {
          this.buildCandidateStrip();
        } else {
          this.buildIconToolbar();
        }
      }
    }
    .width('100%')
    .backgroundColor(ImeTheme.BG_BAR)
  }

  @Builder
  private buildCandidateStrip() {
    Row() {
      if (this.candidates.length === 0) {
        Text(this.isDictReady ? $r('app.string.empty_candidates_hint') : $r('app.string.dict_loading'))
          .fontSize(13)
          .fontColor(ImeTheme.TEXT_HINT)
          .padding({ left: 12 })
          .layoutWeight(1)
      } else {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(
              this.candidates,
              (item: CandidateItemModel) => {
                Row({ space: 4 }) {
                  Text(item.text)
                    .fontSize(17)
                    .fontWeight(item.index === this.highlightedIndex ? FontWeight.Bold : FontWeight.Normal)
                    .fontColor(item.index === this.highlightedIndex ? ImeTheme.ACCENT_BLUE : ImeTheme.TEXT_PRIMARY)
                  if (item.comment.length > 0) {
                    Text(item.comment)
                      .fontSize(11)
                      .fontColor(ImeTheme.TEXT_SECONDARY)
                  }
                }
                .borderRadius(6)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .onClick((): void => {
                  this.onSelectCandidate(item.index);
                })
              },
              (item: CandidateItemModel): string => `${item.index}_${item.text}`
            )
          }
          .padding({ left: 8, right: 8 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      }

      Button($r('app.string.toolbar_expand'))
        .width(42)
        .height(ImeConstants.CANDIDATE_BAR_HEIGHT_VP)
        .fontSize(18)
        .fontColor(ImeTheme.TEXT_SECONDARY)
        .backgroundColor(ImeTheme.TRANSPARENT)
        .onClick((): void => {
          this.onToggleExpand();
        })
    }
    .height(ImeConstants.CANDIDATE_BAR_HEIGHT_VP)
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private buildIconToolbar() {
    Row() {
      this.buildCircleButton(
        $r('app.string.toolbar_brand'),
        this.panelMode === KeyboardPanelMode.QUICK_MENU,
        true,
        (): void => {
          this.onOpenQuickMenu();
        }
      );
      this.buildCircleButton(
        $r('app.string.toolbar_emoji'),
        this.panelMode === KeyboardPanelMode.EMOJI,
        false,
        (): void => {
          this.onOpenEmoji();
        }
      );
      this.buildCircleButton(
        $r('app.string.toolbar_keyboard'),
        this.panelMode === KeyboardPanelMode.LAYOUT_PICKER,
        false,
        (): void => {
          this.onOpenLayoutPicker();
        }
      );
      this.buildCircleButton(
        $r('app.string.toolbar_voice'),
        this.panelMode === KeyboardPanelMode.VOICE,
        false,
        (): void => {
          this.onOpenVoice();
        }
      );
      this.buildCircleButton(
        this.isTraditional ? $r('app.string.toolbar_traditional') : $r('app.string.toolbar_simplified'),
        this.isTraditional,
        false,
        (): void => {
          this.onToggleCharset();
        }
      );
      this.buildCircleButton(
        $r('app.string.toolbar_hide'),
        false,
        false,
        (): void => {
          this.onHideKeyboard();
        }
      );
    }
    .width('100%')
    .height(ImeConstants.CANDIDATE_BAR_HEIGHT_VP)
    .padding({ left: 10, right: 10 })
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private buildCircleButton(
    label: Resource,
    isActive: boolean,
    isBrand: boolean,
    onTap: () => void
  ) {
    Button(label)
      .width(36)
      .height(36)
      .borderRadius(18)
      .padding(0)
      .fontSize(isBrand ? 16 : 15)
      .fontWeight(isBrand ? FontWeight.Bolder : FontWeight.Medium)
      .fontColor(isActive ? ImeTheme.ACCENT_BLUE : ImeTheme.TEXT_PRIMARY)
      .backgroundColor(ImeTheme.BG_KEY)
      .onClick((): void => {
        onTap();
      })
  }
}
