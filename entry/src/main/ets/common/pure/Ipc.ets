// 纯逻辑模块汇总（设置 ↔ 输入法进程 RPC 区）：每个模块一行 side-effect import，接进 hvigor 编译图做 ArkTS 检查。
// 见 ../PureModules.ets。按字母序追加。
import '../../ipc/LinkHub';
import '../../ipc/RpcBackends';
import '../../ipc/RpcMethods';
import '../../ipc/RpcProtocol';
import '../../ipc/SyncRpc';
