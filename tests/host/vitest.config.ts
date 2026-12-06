// .ets 纯逻辑模块按 TypeScript 编译后在 node 上跑。
// 只适用于不 import @kit.* / @ohos.* 、不用 ArkUI 装饰器的模块——这类模块放
// entry/src/main/ets 下与 UI 分开（约定见 AGENTS.md「纯逻辑模块」）。
import { defineConfig } from 'vitest/config';

export default defineConfig({
  resolve: {
    extensions: ['.ets', '.ts', '.js'],
  },
  // vite 8 起用 oxc 转译；.ets 不在默认匹配里，显式按 TS 处理
  oxc: {
    include: /\.(ets|ts)$/,
    lang: 'ts',
  },
  test: {
    include: ['**/*.test.ts'],
    exclude: ['node_modules/**'],
  },
});
