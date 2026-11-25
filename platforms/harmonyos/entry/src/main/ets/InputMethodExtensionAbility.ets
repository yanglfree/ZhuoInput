import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { Want } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { ImeConstants } from './constants/ImeConstants';
import { EngineBridgeService } from './services/EngineBridgeService';
import { KeyboardControllerService } from './services/KeyboardControllerService';
import { Logger } from './utils/Logger';
import { KeyboardViewModel } from './viewmodels/KeyboardViewModel';

export default class ZhuoInputExtensionAbility extends InputMethodExtensionAbility {
  private readonly engineBridge: EngineBridgeService = new EngineBridgeService();
  private readonly controller: KeyboardControllerService = new KeyboardControllerService(this.engineBridge);
  private panel: inputMethodEngine.Panel | undefined = undefined;

  public onCreate(want: Want): void {
    Logger.info(`ZhuoInput onCreate ability: ${want.abilityName ?? ''}`);
    const userDir: string = this.context.filesDir;
    const dictPath: string = `${this.context.resourceDir}/${ImeConstants.DICT_FILENAME}`;
    this.engineBridge.init(dictPath, userDir);

    const viewModel: KeyboardViewModel = new KeyboardViewModel(this.controller);
    AppStorage.setOrCreate<KeyboardViewModel>(ImeConstants.STORAGE_KEY_VIEW_MODEL, viewModel);

    this.registerImeCallbacks();
    this.createKeyboardPanel();
  }

  public onDestroy(): void {
    Logger.info('ZhuoInput onDestroy');
    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    if (this.panel !== undefined) {
      ability.destroyPanel(this.panel).catch((err: Error): void => {
        Logger.error(`Failed to destroy panel: ${err.message}`);
      });
    }
  }

  private registerImeCallbacks(): void {
    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    ability.on(
      'inputStart',
      (_kbController: inputMethodEngine.KeyboardController, client: inputMethodEngine.TextInputClient): void => {
        this.controller.attachClient(client);
      }
    );
    ability.on('inputStop', (): void => {
      this.controller.detachClient();
    });

    const delegate: inputMethodEngine.KeyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    delegate.on('keyDown', (keyEvent: inputMethodEngine.KeyEvent): boolean => {
      const unicode: number = keyEvent.keyCode >= ImeConstants.KEYCODE_A
        && keyEvent.keyCode <= ImeConstants.KEYCODE_Z
        ? (97 + (keyEvent.keyCode - ImeConstants.KEYCODE_A))
        : 0;
      return this.controller.handleHardwareKey(
        ImeConstants.KEY_EVENT_DOWN,
        keyEvent.keyCode,
        unicode,
        0
      );
    });
    delegate.on('keyUp', (keyEvent: inputMethodEngine.KeyEvent): boolean => {
      return this.controller.handleHardwareKey(ImeConstants.KEY_EVENT_UP, keyEvent.keyCode, 0, 0);
    });
  }

  private createKeyboardPanel(): void {
    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    const panelInfo: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
      flag: inputMethodEngine.PanelFlag.FLG_FIXED
    };
    ability.createPanel(this.context, panelInfo).then((createdPanel: inputMethodEngine.Panel): void => {
      this.panel = createdPanel;
      const defaultDisplay: display.Display = display.getDefaultDisplaySync();
      const widthPx: number = defaultDisplay.width;
      const heightPx: number = vp2px(ImeConstants.DEFAULT_KEYBOARD_HEIGHT_VP);
      createdPanel.resize(widthPx, heightPx).catch((err: Error): void => {
        Logger.error(`Failed to resize panel: ${err.message}`);
      });
      createdPanel.setUiContent(ImeConstants.ROUTE_SOFT_KEYBOARD).catch((err: Error): void => {
        Logger.error(`Failed to setUiContent: ${err.message}`);
      });
    }).catch((err: Error): void => {
      Logger.error(`Failed to create keyboard panel: ${err.message}`);
    });
  }
}
