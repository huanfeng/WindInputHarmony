// 移植自安卓 app/src/test/.../settings/DictStatsFormatTest.kt（用例一一对应）
// 词库统计的文字与电脑版对话框（stats_dialog.rs 的用例）逐字对得上
import { describe, expect, it } from 'vitest';
import { TomlTable } from '../../../entry/src/main/ets/common/Toml';
import {
  statsCharFull, statsCharsets, statsCodeLen, statsColumns, statsDup, statsExtra, statsFreq, statsLayers,
  statsMainDup, statsOverview, statsOverviewLines, statsScope, statsShortCodes, statsStatus, statsTop,
} from '../../../entry/src/main/ets/settings/DictStatsFormat';

const json = (s: string) => JSON.parse(s) as TomlTable;
const toMap = (pairs: Array<{ name: string; value: string }>) => new Map(pairs.map((p) => [p.name, p.value]));

const codetable = json(`
{"schemaId":"wubi86","schemaName":"五笔 86","engineType":"codetable","cached":true,
 "layers":[
   {"id":"main","label":"极点五笔主词库","kind":"main","enabled":true,"failed":false,"entries":120000,"chars":30000,"words":89000,"other":1000},
   {"id":"ext","label":"扩展","kind":"extra","enabled":false,"failed":false},
   {"id":"bad","label":"坏的","kind":"extra","enabled":true,"failed":true},
   {"id":"u","label":"我的","kind":"userLib","enabled":true,"failed":false,"entries":3,"chars":0,"words":3,"other":0}],
 "total":{"entries":120003,"uniqueChars":29000,"uniqueWords":88000,"byLen":{"1":30000,"2":60000,"3":10000,"4":15000,"5+":4003},"other":1000,"multiCodeChars":5000},
 "codeLen":{"char":{"1":25,"2":600,"3":3000,"4":26000,"5+":0},"word":{"1":0,"2":0,"3":0,"4":89000,"5+":0}},
 "shortCodes":{"levels":{"3":3748,"1":50,"2":654},"charsWithShort":4124},
 "dup":{"groups":9550,"entries":21814,"nonFirst":12000,"max":41,"maxCode":"cccc",
        "charFull":{"groups":2889,"chars":6402,"max":12,"top":[]},
        "main":{"groups":8913,"entries":20294,"max":13,"maxCode":"wyve"},
        "top":[{"code":"cccc","size":41,"texts":["又","叉"]},{"code":"aaaa","size":3,"texts":["工"]}]},
 "charsets":[{"key":"common_han_1","label":"通规一级","size":3500,"missing":2,"missingChars":["䶮"],"staticDup":120,"dupGroups":100,"dynRate":0.01234,"avgCodeLen":2.4567},
             {"key":"common_han_12","label":"通规一二级","size":6500,"missing":10,"missingChars":[],"staticDup":null,"dupGroups":null,"dynRate":null,"avgCodeLen":null}],
 "pinyin":null,"freqSource":"白霜拼音字表（8105 + 41448）",
 "computedAtMs":0,"elapsedMs":120,
 "user":{"userWords":7,"tempWords":2}}
`);

describe('DictStatsFormat', () => {
  it('overviewCountsAndUserWords', () => {
    const o = toMap(statsOverview(codetable));
    expect(o.get('系统词库词条')).toBe('120,003');
    expect(o.get('单字（去重）')).toBe('29,000');
    expect(o.get('五字及以上')).toBe('4,003');
    expect(o.get('用户词')).toBe('7');
    expect(o.get('临时词')).toBe('2');
  });

  it('overviewLinesGroupTheSameNumbers', () => {
    const lines = statsOverviewLines(codetable);
    expect(lines[0].title).toBe('系统词库词条 120,003');
    expect(lines[0].detail).toBe('系统词库（已启用 3 / 4）');
    expect(lines[1].detail).toBe('单字 29,000 · 词组 88,000');
    expect(lines[2].detail).toBe('二字 60,000 · 三字 10,000 · 四字 15,000 · 五字及以上 4,003');
    expect(lines[3].detail).toBe('其他 1,000 · 用户词 7 · 临时词 2');
  });

  it('layersShowStatusForDisabledAndFailed', () => {
    expect(statsScope(codetable)).toBe('范围：系统词库（已启用 3 / 4）');
    const rows = statsLayers(codetable);
    expect(rows[0].title).toBe('极点五笔主词库（主）');
    expect(rows[0].detail).toBe('条目 120,000 · 单字 30,000 · 词组 89,000 · 其他 1,000');
    expect(rows[1].detail).toBe('未启用');
    expect(rows[2].detail).toBe('加载失败');
    expect(rows[3].title).toBe('用户分库：我的');
  });

  it('codetableLinesMatchDesktopWording', () => {
    expect(statsShortCodes(codetable)).toBe('简码：一级 50 · 二级 654 · 三级 3,748（有简码的字 4,124）');
    expect(statsDup(codetable)).toBe('重码组 9,550 · 涉及 21,814 条 · 最大 41 个（编码 cccc）');
    expect(statsMainDup(codetable)).toBe('主库：重码组 8,913 · 涉及 20,294 条 · 最大 13 个（编码 wyve）');
    expect(statsCharFull(codetable)).toBe('单字全码：重码组 2,889 · 涉及 6,402 字 · 最大 12');
    expect(statsExtra(codetable)).toBe('多码字 5,000');
    expect(statsCodeLen(codetable)[0].detail).toBe('1 码 25 · 2 码 600 · 3 码 3,000 · 4 码 26,000 · ≥5 码 0');
    expect(statsFreq(codetable)).toBe('字频：白霜拼音字表（8105 + 41448）（同字各读音权重之和）');
  });

  it('topAndCharsets', () => {
    const top = statsTop(codetable, 1);
    expect(top.length).toBe(1);
    expect(top[0].title).toBe('cccc · 41 个');
    expect(top[0].detail).toBe('又 叉');
    const cs = statsCharsets(codetable);
    expect(cs[0].detail).toBe('字数 3,500 · 未收 2 · 静重 120 · 选重率 1.234% · 加权码长 2.46');
    expect(cs[1].detail).toBe('字数 6,500 · 未收 10 · 静重 — · 选重率 — · 加权码长 —');
  });

  it('pinyinUsesSameCodeWordingAndNoCodetableLines', () => {
    const v = json(`{"schemaId":"pinyin","schemaName":"拼音","engineType":"pinyin",
        "total":{"entries":10,"multiCodeChars":9042},"pinyin":{"syllables":424,"zeroWeight":45138},
        "dup":{"groups":41330,"max":30,"maxCode":"yi"},"charsets":[{"label":"通规全表","size":8105,"missing":3}]}`);
    expect(statsDup(v)).toBe('同码多词的编码 41,330 个 · 最多一码 30 个（yi）');
    expect(statsExtra(v)).toBe('多音字 9,042 · 音节 424 · 零权重条目 45,138');
    expect(statsShortCodes(v)).toBeNull();
    expect(statsMainDup(v)).toBeNull();
    expect(statsFreq(v)).toBeNull();
    expect(statsCodeLen(v)).toEqual([]);
    expect(statsCharsets(v)[0].detail).toBe('字数 8,105 · 未收 3');
  });

  it('mixedSplitsIntoMembersAndStatusSumsElapsed', () => {
    const v = json(`{"schemaId":"wp","engineType":"mixed","members":[
        {"schemaName":"五笔 86","engineType":"codetable","cached":true,"computedAtMs":3600000,"elapsedMs":100},
        {"schemaName":"拼音","engineType":"pinyin","cached":false,"computedAtMs":3600000,"elapsedMs":250}]}`);
    expect(statsColumns(v).map((c) => c['schemaName'])).toEqual(['五笔 86', '拼音']);
    // 安卓把默认时区设成 UTC 再取；这里直接传时区偏移 0
    expect(statsStatus(v, 0)).toBe('统计于 01:00:00 · 用时 0.35 s');
    expect(statsStatus(codetable)).toBe('统计于  · 用时 0.12 s（缓存）');
  });

  it('englishOverviewByLetters', () => {
    const v = json('{"engineType":"english","total":{"entries":5,"uniqueWords":5,"byLen":{"5+":2}},"user":null}');
    const o = toMap(statsOverview(v));
    expect(o.get('5 字母及以上')).toBe('2');
    expect(o.get('用户词')).toBeUndefined();
  });
});
