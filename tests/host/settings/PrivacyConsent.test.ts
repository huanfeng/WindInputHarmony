import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  CONSENT_AGREE, CONSENT_DECLINE, CONSENT_VERSION, consentValid, needsConsent, offlineForm,
} from '../../../entry/src/main/ets/settings/PrivacyConsent';
import { SyncForm } from '../../../entry/src/main/ets/settings/sync/SyncModel';

const ets = join(__dirname, '../../../entry/src/main/ets');

describe('PrivacyConsent', () => {
  it('asksUntilCurrentVersionAgreed', () => {
    expect(consentValid(0)).toBe(false);
    expect(consentValid(CONSENT_VERSION - 1)).toBe(false);
    expect(consentValid(CONSENT_VERSION)).toBe(true);
  });

  it('gatesEveryPageExceptDevPages', () => {
    for (const p of ['pages/Index', 'pages/ShareTo', 'pages/TestPad']) {
      expect(needsConsent(p, 0)).toBe(true);
      expect(needsConsent(p, CONSENT_VERSION)).toBe(false);
    }
    expect(needsConsent('pages/dev/InputDev', 0)).toBe(false);
  });

  // 应用市场要求两个选项都明确，「好的」「我知道了」不算
  it('offersExplicitChoice', () => {
    expect(CONSENT_AGREE).toBe('同意');
    expect(CONSENT_DECLINE).toContain('不同意');
  });

  // 两个入口都经 ConsentGate 加载页面，不能绕过
  it('abilitiesLoadThroughGate', () => {
    for (const f of ['entryability/EntryAbility.ets', 'shareability/ShareAbility.ets']) {
      const s = readFileSync(join(ets, f), 'utf8');
      expect(s).toContain('new ConsentGate(');
      expect(s).not.toContain('.loadContent(');
    }
  });

  it('revokeTurnsOffSyncAndLinkOnly', () => {
    expect(offlineForm(new SyncForm())).toBeNull();
    const base = new SyncForm();
    const on = base.copy({ enabled: true, intervalMin: 30, clip: base.clip.copy({ enabled: true }) });
    const off = offlineForm(on)!;
    expect(off.enabled).toBe(false);
    expect(off.clip.enabled).toBe(false);
    expect(off.intervalMin).toBe(30);
    expect(offlineForm(base.copy({ clip: base.clip.copy({ enabled: true }) }))!.clip.enabled).toBe(false);
  });
});
