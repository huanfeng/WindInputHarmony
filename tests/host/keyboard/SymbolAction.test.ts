// 移植自安卓 app/src/test/.../keyboard/SymbolActionTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { KeyAction } from '../../../entry/src/main/ets/keyboard/KeyboardLayout';
import { symbolActionFor } from '../../../entry/src/main/ets/keyboard/SymbolAction';

describe('SymbolAction', () => {
  it('asciiGoesThroughEngine', () => {
    expect(symbolActionFor('!', true)).toEqual(KeyAction.text('!'));
    expect(symbolActionFor('&', false)).toEqual(KeyAction.text('&'));
  });

  it('nonAsciiRightQuoteCommitsDirectlyWhenChinesePunct', () => {
    expect(symbolActionFor('”', true)).toEqual(KeyAction.commit('”'));
  });

  it('fullWidthQuoteFallsBackToAsciiWhenChinesePunctOff', () => {
    expect(symbolActionFor('”', false)).toEqual(KeyAction.text('"'));
    expect(symbolActionFor('“', false)).toEqual(KeyAction.text('"'));
  });

  it('otherNonAsciiCommitsDirectly', () => {
    expect(symbolActionFor('、', false)).toEqual(KeyAction.commit('、'));
  });
});
