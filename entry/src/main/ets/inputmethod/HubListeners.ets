// 视图 Listener → 输入法中枢的转接（安卓里 WindInputImeService 直接 implements 各 Listener；
// ArkTS 的类只能 implements 接口、不能多继承抽象类，于是每个 Listener 一个小适配类，方法原样转给中枢）。
import type { EngineCommand, LeadingReadingInfo } from 'libwind_harmony.so';
import {
  BarViewListener, CandidateBarListener, ClipboardWindowListener, EditAction, EmojiWindowListener,
  ExpandedCandidatesListener, KeyboardSelectListener, KeyboardViewListener, KeyOptions, QuickPanelListener,
  QuickPanelTarget, SymbolWindowListener, TextEditingListener, ToolbarAction,
} from './ViewContracts';
import { KeyAction } from '../keyboard/KeyboardLayout';
import { ToolbarItem } from '../keyboard/ToolbarItem';
import { SchemaEntry } from '../core/SchemaEntry';
import { BackspaceGestureListener } from '../keyboard/BackspaceGestureMachine';
import { KeyGeom } from '../keyboard/TouchCode';

/** 中枢对各 Listener 的实现（方法名与安卓 WindInputImeService 一致） */
export interface ImeHub {
  // KeyboardView.Listener
  onKeyAction(action: KeyAction, shifted: boolean): void;
  onCursorMove(delta: number): void;
  onBackspaceSelect(count: number): void;
  onBackspaceSwipeDelete(): void;
  onBackspaceDeleteBeforeCursor(): void;
  onBackspaceClearAll(): void;
  onBackspaceRestore(): void;
  canRestoreDeleted(): boolean;
  onKeyFunc(name: string): void;
  onSideReading(index: number): void;
  onKeyPhrase(code: string): void;
  onKeyLongPress(action: KeyAction): void;
  longPressOptions(action: KeyAction): KeyOptions | null;
  onLongPressOption(action: KeyAction, index: number | null): void;
  onSideCustomize(t9: boolean): void;
  onKeyTouch(x: number, y: number, valid: boolean): void;
  onKeyGeometry(keys: KeyGeom[]): void;
  // BarView / CandidateBarView
  onToolbarAction(action: ToolbarAction): void;
  onToggleExpanded(): void;
  onNeedMoreCandidates(): void;
  onPasteSuggestion(text: string): void;
  onToolbarItem(item: ToolbarItem): void;
  onBarTouch(down: boolean): void;
  onCandidateSelected(index: number): void;
  onCandidateLongPressed(index: number): void;
  // 面板
  onPasteText(text: string): void;
  onPickImage(id: string): void;
  onReadClip(): void;
  onClipAccess(): void;
  onBackToKeyboard(): void;
  onEmojiSelected(emoji: string): void;
  onEmojiBackspace(): void;
  emojiBackspaceGesture(): BackspaceGestureListener;
  onExpandedCandidateSelected(index: number): void;
  onExpandedCandidateLongPressed(index: number): void;
  onReadingTapped(reading: LeadingReadingInfo): void;
  onQuickCommand(cmd: EngineCommand): void;
  onOpenPanel(target: QuickPanelTarget): void;
  onOpenSettings(): void;
  onSwitchInputMethod(): void;
  voiceInputAvailable(): boolean;
  onVoiceInput(): void;
  incognito(): boolean;
  incognitoForced(): boolean;
  onToggleIncognito(): void;
  oneHand(): boolean;
  onToggleOneHand(): void;
  toolbarPins(): ToolbarItem[];
  onToolbarPinsChanged(pins: ToolbarItem[]): void;
  tempPinyinAvailable(): boolean;
  onToolbarItemFromPanel(item: ToolbarItem): void;
  onEditAction(action: EditAction): void;
  isSelecting(): boolean;
  editBackspaceGesture(): BackspaceGestureListener;
  onSymbolSelected(symbol: string): void;
  onSymbolBackspace(): void;
  symbolBackspaceGesture(): BackspaceGestureListener;
  onSymbolBack(): void;
  isSymbolLocked(): boolean;
  onSymbolLockChanged(locked: boolean): void;
  onSymbolPageShown(shown: boolean): void;
  quickSchemas(): SchemaEntry[];
  onKeyboardSelectSchema(index: number, t9: boolean): void;
  t9CapableSchemas(schemas: SchemaEntry[]): Set<string>;
  t9Schemas(): Set<string>;
  onKeyboardManage(): void;
}

export class HubKeyboardListener extends KeyboardViewListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onKeyAction(action: KeyAction, shifted: boolean): void {
    this.hub.onKeyAction(action, shifted);
  }

  onCursorMove(delta: number): void {
    this.hub.onCursorMove(delta);
  }

  onBackspaceSelect(count: number): void {
    this.hub.onBackspaceSelect(count);
  }

  onBackspaceSwipeDelete(): void {
    this.hub.onBackspaceSwipeDelete();
  }

  onBackspaceDeleteBeforeCursor(): void {
    this.hub.onBackspaceDeleteBeforeCursor();
  }

  onBackspaceClearAll(): void {
    this.hub.onBackspaceClearAll();
  }

  onBackspaceRestore(): void {
    this.hub.onBackspaceRestore();
  }

  canRestoreDeleted(): boolean {
    return this.hub.canRestoreDeleted();
  }

  onKeyFunc(name: string): void {
    this.hub.onKeyFunc(name);
  }

  onSideReading(index: number): void {
    this.hub.onSideReading(index);
  }

  onKeyPhrase(code: string): void {
    this.hub.onKeyPhrase(code);
  }

  onKeyLongPress(action: KeyAction): void {
    this.hub.onKeyLongPress(action);
  }

  longPressOptions(action: KeyAction): KeyOptions | null {
    return this.hub.longPressOptions(action);
  }

  onLongPressOption(action: KeyAction, index: number | null): void {
    this.hub.onLongPressOption(action, index);
  }

  onSideCustomize(t9: boolean): void {
    this.hub.onSideCustomize(t9);
  }

  onKeyTouch(x: number, y: number, valid: boolean): void {
    this.hub.onKeyTouch(x, y, valid);
  }

  onKeyGeometry(keys: KeyGeom[]): void {
    this.hub.onKeyGeometry(keys);
  }
}

export class HubBarListener extends BarViewListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onToolbarAction(action: ToolbarAction): void {
    this.hub.onToolbarAction(action);
  }

  onToggleExpanded(): void {
    this.hub.onToggleExpanded();
  }

  onNeedMoreCandidates(): void {
    this.hub.onNeedMoreCandidates();
  }

  onPasteSuggestion(text: string): void {
    this.hub.onPasteSuggestion(text);
  }

  onToolbarItem(item: ToolbarItem): void {
    this.hub.onToolbarItem(item);
  }

  onBarTouch(down: boolean): void {
    this.hub.onBarTouch(down);
  }
}

export class HubCandidateListener extends CandidateBarListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onCandidateSelected(index: number): void {
    this.hub.onCandidateSelected(index);
  }

  onCandidateLongPressed(index: number): void {
    this.hub.onCandidateLongPressed(index);
  }
}

export class HubClipboardListener extends ClipboardWindowListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onPasteText(text: string): void {
    this.hub.onPasteText(text);
  }

  onPickImage(id: string): void {
    this.hub.onPickImage(id);
  }

  onReadClip(): void {
    this.hub.onReadClip();
  }

  onClipAccess(): void {
    this.hub.onClipAccess();
  }

  onBackToKeyboard(): void {
    this.hub.onBackToKeyboard();
  }
}

export class HubEmojiListener extends EmojiWindowListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onEmojiSelected(emoji: string): void {
    this.hub.onEmojiSelected(emoji);
  }

  onEmojiBackspace(): void {
    this.hub.onEmojiBackspace();
  }

  emojiBackspaceGesture(): BackspaceGestureListener {
    return this.hub.emojiBackspaceGesture();
  }

  onBackToKeyboard(): void {
    this.hub.onBackToKeyboard();
  }
}

export class HubExpandedListener extends ExpandedCandidatesListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onExpandedCandidateSelected(index: number): void {
    this.hub.onExpandedCandidateSelected(index);
  }

  onExpandedCandidateLongPressed(index: number): void {
    this.hub.onExpandedCandidateLongPressed(index);
  }

  onNeedMoreCandidates(): void {
    this.hub.onNeedMoreCandidates();
  }

  onReadingTapped(reading: LeadingReadingInfo): void {
    this.hub.onReadingTapped(reading);
  }
}

export class HubQuickPanelListener extends QuickPanelListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onQuickCommand(cmd: EngineCommand): void {
    this.hub.onQuickCommand(cmd);
  }

  onOpenPanel(target: QuickPanelTarget): void {
    this.hub.onOpenPanel(target);
  }

  onOpenSettings(): void {
    this.hub.onOpenSettings();
  }

  onBackToKeyboard(): void {
    this.hub.onBackToKeyboard();
  }

  onSwitchInputMethod(): void {
    this.hub.onSwitchInputMethod();
  }

  voiceInputAvailable(): boolean {
    return this.hub.voiceInputAvailable();
  }

  onVoiceInput(): void {
    this.hub.onVoiceInput();
  }

  incognito(): boolean {
    return this.hub.incognito();
  }

  incognitoForced(): boolean {
    return this.hub.incognitoForced();
  }

  onToggleIncognito(): void {
    this.hub.onToggleIncognito();
  }

  oneHand(): boolean {
    return this.hub.oneHand();
  }

  onToggleOneHand(): void {
    this.hub.onToggleOneHand();
  }

  toolbarPins(): ToolbarItem[] {
    return this.hub.toolbarPins();
  }

  onToolbarPinsChanged(pins: ToolbarItem[]): void {
    this.hub.onToolbarPinsChanged(pins);
  }

  tempPinyinAvailable(): boolean {
    return this.hub.tempPinyinAvailable();
  }

  onToolbarItemFromPanel(item: ToolbarItem): void {
    this.hub.onToolbarItemFromPanel(item);
  }
}

export class HubTextEditingListener extends TextEditingListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onEditAction(action: EditAction): void {
    this.hub.onEditAction(action);
  }

  isSelecting(): boolean {
    return this.hub.isSelecting();
  }

  onBackToKeyboard(): void {
    this.hub.onBackToKeyboard();
  }

  editBackspaceGesture(): BackspaceGestureListener {
    return this.hub.editBackspaceGesture();
  }
}

export class HubSymbolListener extends SymbolWindowListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onSymbolSelected(symbol: string): void {
    this.hub.onSymbolSelected(symbol);
  }

  onSymbolBackspace(): void {
    this.hub.onSymbolBackspace();
  }

  symbolBackspaceGesture(): BackspaceGestureListener {
    return this.hub.symbolBackspaceGesture();
  }

  onSymbolBack(): void {
    this.hub.onSymbolBack();
  }

  isSymbolLocked(): boolean {
    return this.hub.isSymbolLocked();
  }

  onSymbolLockChanged(locked: boolean): void {
    this.hub.onSymbolLockChanged(locked);
  }

  onSymbolPageShown(shown: boolean): void {
    this.hub.onSymbolPageShown(shown);
  }
}

export class HubKeyboardSelectListener extends KeyboardSelectListener {
  private hub: ImeHub;

  constructor(hub: ImeHub) {
    super();
    this.hub = hub;
  }

  onQuickCommand(cmd: EngineCommand): void {
    this.hub.onQuickCommand(cmd);
  }

  quickSchemas(): SchemaEntry[] {
    return this.hub.quickSchemas();
  }

  onBackToKeyboard(): void {
    this.hub.onBackToKeyboard();
  }

  onKeyboardSelectSchema(index: number, t9: boolean): void {
    this.hub.onKeyboardSelectSchema(index, t9);
  }

  t9CapableSchemas(schemas: SchemaEntry[]): Set<string> {
    return this.hub.t9CapableSchemas(schemas);
  }

  t9Schemas(): Set<string> {
    return this.hub.t9Schemas();
  }

  onKeyboardManage(): void {
    this.hub.onKeyboardManage();
  }
}

/** 面板里的退格键：单次删除沿用各面板自己的处理，滑动手势与键盘退格同一套宿主实现（安卓 panelBackspace） */
export class PanelBackspace extends BackspaceGestureListener {
  private hub: ImeHub;
  private deleteFn: () => void;
  private delayFn: () => number;
  private swipeFn: () => boolean;

  constructor(hub: ImeHub, deleteFn: () => void, delayFn: () => number, swipeFn: () => boolean) {
    super();
    this.hub = hub;
    this.deleteFn = deleteFn;
    this.delayFn = delayFn;
    this.swipeFn = swipeFn;
  }

  onDelete(): void {
    this.deleteFn();
  }

  longPressDelayMs(): number {
    return this.delayFn();
  }

  onSelect(count: number): void {
    this.hub.onBackspaceSelect(count);
  }

  onSelectionDelete(): void {
    this.hub.onBackspaceSwipeDelete();
  }

  onDeleteBeforeCursor(): void {
    this.hub.onBackspaceDeleteBeforeCursor();
  }

  onClearAll(): void {
    this.hub.onBackspaceClearAll();
  }

  onRestoreDeleted(): void {
    this.hub.onBackspaceRestore();
  }

  canRestoreDeleted(): boolean {
    return this.hub.canRestoreDeleted();
  }

  swipeEnabled(): boolean {
    return this.swipeFn();
  }
}
