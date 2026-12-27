# Fixtures

本目录只存放极小、明显合成的文本夹具，供 `scripts/verify.sh` 做正例/负例冒烟断言。所有值均为占位符或 RFC 2606 保留示例域名，不含任何真实账号、密钥、邮箱、设备或路径。

- `d3200-auth.synthetic.json`：授权文件正例。`accountId` 为 40 个 `0`，`bindingKeyHex` 为 64 个 `0`（合法 64 位十六进制格式），`email` 为 `synthetic@example.invalid`，对应 `Sources/OpenBeanKit/Binding.swift` 中 `BindingCredentials` 的解析规则（`accountId` 非空且不超过 250 字节、`bindingKeyHex` 恰为 64 位十六进制、可选 `email`）。
- `d3200-auth.bad-hex.json`：负例，`bindingKeyHex` 非 64 位十六进制，必须被解析规则拒绝。
- `d3200-auth.missing-field.json`：负例，缺少 `bindingKeyHex` 字段，必须被解析规则拒绝。
- `seq-range.synthetic.json`：序号区间样例，对应 `Sources/OpenBeanKit/SeqRanges.swift` 的闭区间语义：`[0,123]` 与 `[128,255]` 两段共 252 个序号；在 `0..<256` 中缺失 `[124,127]`。

注意：夹具文件名带 `.synthetic.json` / `.bad-hex.json` / `.missing-field.json` 后缀，避免与 `.gitignore` 中的真实凭据文件名规则冲突；切勿将任何真实 `d3200-auth.json` 放入本目录。
