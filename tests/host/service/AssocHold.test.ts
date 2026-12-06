// 移植自安卓 app/src/test/.../service/AssocHoldTest.kt（用例一一对应）
import { beforeEach, describe, expect, it } from 'vitest';
import { AssocHold, AssocHoldReason as Reason } from '../../../entry/src/main/ets/service/AssocHold';

describe('AssocHold', () => {
  let sent: boolean[];
  let hold: AssocHold;
  beforeEach(() => {
    sent = [];
    hold = new AssocHold((on: boolean) => { sent.push(on); });
  });

  it('按下暂停、松手恢复', () => {
    hold.set(Reason.TOUCH, true);
    hold.set(Reason.TOUCH, false);
    expect(sent).toEqual([true, false]);
  });

  it('来源交叠时全部结束才恢复', () => {
    hold.set(Reason.TOUCH, true);
    hold.set(Reason.POPUP, true); // 长按弹出提示卡
    hold.set(Reason.TOUCH, false); // 松手，卡片还开着
    expect(sent).toEqual([true]);
    hold.set(Reason.POPUP, false);
    expect(sent).toEqual([true, false]);
  });

  it('重复报同一状态不重复通知', () => {
    hold.set(Reason.EXPANDED, true);
    hold.set(Reason.EXPANDED, true);
    hold.set(Reason.TOUCH, false);
    hold.set(Reason.EXPANDED, false);
    hold.set(Reason.EXPANDED, false);
    expect(sent).toEqual([true, false]);
  });
});
