/** Java String.hashCode：逐 UTF-16 单元 h = 31h + c，按 32 位有符号回绕 */
export function javaStringHashCode(s: string): number {
  let h = 0;
  for (let i = 0; i < s.length; i++) {
    h = (h * 31 + s.charCodeAt(i)) | 0;
  }
  return h;
}
