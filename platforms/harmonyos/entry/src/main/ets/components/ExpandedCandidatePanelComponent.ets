import { ImeConstants } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import { CandidateItemModel } from '../models/ImeModels';

@Component
export struct ExpandedCandidatePanelComponent {
  @Prop candidates: CandidateItemModel[] = [];
  @Prop showT9Rail: boolean = false;
  @Prop t9Syllables: string[] = [];
  @Prop activeT9Syllable: string = '';
  @Prop isSingleCharOnly: boolean = false;
  @Prop canFilterSingleChar: boolean = false;
  public onSelectCandidate: (globalIndex: number) => void = (): void => {};
  public onSuppressCandidate: (globalIndex: number) => void = (): void => {};
  public onT9SyllableTap: (syllable: string) => void = (): void => {};
  public onClose: () => void = (): void => {};
  public onBackspace: () => void = (): void => {};
  public onReset: () => void = (): void => {};
  public onToggleSingleChar: () => void = (): void => {};

  build() {
    Row() {
      if (this.showT9Rail && this.t9Syllables.length > 0) {
        this.buildT9SyllableRail();
      }
      this.buildCandidateGrid();
      this.buildRightActionColumn();
    }
    .width('100%')
    .height(ImeConstants.EXPANDED_DECK_HEIGHT_VP)
    .backgroundColor(ImeTheme.BG_KEY)
  }

  @Builder
  private buildT9SyllableRail() {
    List() {
      ForEach(
        this.t9Syllables,
        (syl: string) => {
          ListItem() {
            Text(syl)
              .width('100%')
              .height(44)
              .textAlign(TextAlign.Center)
              .fontSize(15)
              .fontWeight(syl === this.activeT9Syllable ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(syl === this.activeT9Syllable ? ImeTheme.ACCENT_BLUE : ImeTheme.TEXT_PRIMARY)
              .backgroundColor(syl === this.activeT9Syllable ? ImeTheme.BG_KEY : ImeTheme.BG_RAIL)
              .border({ width: { bottom: 0.5 }, color: ImeTheme.BORDER_HAIRLINE })
              .onClick((): void => {
                this.onT9SyllableTap(syl);
              })
          }
        },
        (syl: string): string => syl
      )
    }
    .width(56)
    .height('100%')
    .backgroundColor(ImeTheme.BG_RAIL)
    .border({ width: { right: 0.5 }, color: ImeTheme.BORDER_HAIRLINE })
  }

  @Builder
  private buildCandidateGrid() {
    Grid() {
      ForEach(
        this.candidates,
        (item: CandidateItemModel) => {
          GridItem() {
            Text(item.text)
              .width('100%')
              .height(54)
              .textAlign(TextAlign.Center)
              .fontSize(item.text.length >= 3 ? 14 : 18)
              .fontColor(ImeTheme.TEXT_PRIMARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .border({
                width: { right: 0.5, bottom: 0.5 },
                color: ImeTheme.BORDER_HAIRLINE
              })
              .onClick((): void => {
                this.onSelectCandidate(item.index);
              })
              .gesture(
                LongPressGesture({ repeat: false })
                  .onAction((): void => {
                    this.onSuppressCandidate(item.index);
                  })
              )
          }
        },
        (item: CandidateItemModel): string => `${item.index}_${item.text}`
      )
    }
    .columnsTemplate('1fr 1fr 1fr 1fr')
    .layoutWeight(1)
    .height('100%')
    .backgroundColor(ImeTheme.BG_KEY)
  }

  @Builder
  private buildRightActionColumn() {
    Column() {
      this.buildRightActionButton($r('app.string.key_return'), (): void => {
        this.onClose();
      });
      this.buildRightActionButton($r('app.string.key_backspace'), (): void => {
        this.onBackspace();
      });
      this.buildRightActionButton($r('app.string.key_reset'), (): void => {
        this.onReset();
      });
      this.buildDiagonalFilterButton();
    }
    .width(64)
    .height('100%')
    .backgroundColor(ImeTheme.BG_RAIL)
    .border({ width: { left: 0.5 }, color: ImeTheme.BORDER_HAIRLINE })
  }

  @Builder
  private buildRightActionButton(label: Resource, onTap: () => void) {
    Button(label)
      .width('100%')
      .layoutWeight(1)
      .borderRadius(0)
      .fontSize(15)
      .fontColor(ImeTheme.TEXT_PRIMARY)
      .backgroundColor(ImeTheme.BG_RAIL)
      .border({ width: { bottom: 0.5 }, color: ImeTheme.BORDER_HAIRLINE })
      .onClick((): void => {
        onTap();
      })
  }

  @Builder
  private buildDiagonalFilterButton() {
    Stack() {
      Line()
        .width(14)
        .height(16)
        .startPoint([0, 16])
        .endPoint([14, 0])
        .stroke(ImeTheme.TEXT_MUTED)
        .strokeWidth(1)
        .strokeOpacity(0.45)

      Column() {
        Row() {
          Text($r('app.string.filter_all'))
            .fontSize(this.isSingleCharOnly ? 11 : 14)
            .fontWeight(this.isSingleCharOnly ? FontWeight.Normal : FontWeight.Bold)
            .fontColor(this.isSingleCharOnly ? ImeTheme.TEXT_SECONDARY : ImeTheme.TEXT_PRIMARY)
        }
        .width('100%')
        .justifyContent(FlexAlign.Start)

        Row() {
          Text($r('app.string.filter_single'))
            .fontSize(this.isSingleCharOnly ? 14 : 11)
            .fontWeight(this.isSingleCharOnly ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.isSingleCharOnly ? ImeTheme.ACCENT_BLUE : ImeTheme.TEXT_SECONDARY)
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 7, right: 7, top: 6, bottom: 6 })
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width('100%')
    .layoutWeight(1)
    .opacity(this.canFilterSingleChar ? 1.0 : 0.45)
    .backgroundColor(ImeTheme.BG_RAIL)
    .onClick((): void => {
      if (this.canFilterSingleChar) {
        this.onToggleSingleChar();
      }
    })
  }
}
