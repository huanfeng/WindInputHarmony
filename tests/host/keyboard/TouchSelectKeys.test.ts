// 移植自安卓 app/src/test/.../keyboard/TouchSelectKeysTest.kt（用例一一对应）
import { describe, expect, it } from 'vitest';
import { TOUCH_SELECT_OFF, touchSelectBindings } from '../../../entry/src/main/ets/keyboard/TouchSelectKeys';

describe('TouchSelectKeys', () => {
  it('off_and_unknown_bind_nothing', () => {
    expect(touchSelectBindings(TOUCH_SELECT_OFF)).toBe('');
    expect(touchSelectBindings(null)).toBe('');
    expect(touchSelectBindings('nonsense')).toBe('');
  });

  it('presets_map_to_key_action_pairs', () => {
    expect(touchSelectBindings('comma')).toBe(',=select:2');
    expect(touchSelectBindings('period')).toBe('.=select:2');
    expect(touchSelectBindings('comma_period')).toBe(',=select:2 .=select:3');
  });
});
