import { ImeTheme } from '../constants/ImeTheme';

@Component
export struct KeyCapComponent {
  @Prop label: string = '';
  @Prop subLabel: string = '';
  @Prop isActionKey: boolean = false;
  public onTap: () => void = (): void => {};

  build() {
    Button() {
      Column() {
        Text(this.label)
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(ImeTheme.TEXT_PRIMARY)
        if (this.subLabel.length > 0) {
          Text(this.subLabel)
            .fontSize(10)
            .fontColor(ImeTheme.TEXT_MUTED)
        }
      }
      .justifyContent(FlexAlign.Center)
    }
    .type(ButtonType.Normal)
    .backgroundColor(this.isActionKey ? ImeTheme.BG_ACTION_KEY : ImeTheme.BG_KEY)
    .borderRadius(6)
    .height(44)
    .layoutWeight(1)
    .onClick((): void => {
      this.onTap();
    })
  }
}
