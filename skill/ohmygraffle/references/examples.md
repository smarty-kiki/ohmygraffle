# 示例

## 1. 生成流程图

`flow.json`：

```json
{
  "nodes": [
    { "id": "start", "text": "开始", "kind": "roundedRectangle", "preset": "浅蓝" },
    { "id": "verify", "text": "验证身份", "kind": "diamond", "preset": "浅橙" },
    { "id": "profile", "text": "补充资料", "preset": "无填充" },
    { "id": "done", "text": "进入工作台", "preset": "浅绿" }
  ],
  "edges": [
    { "from": "start", "to": "verify", "label": "已填写" },
    { "from": "verify", "to": "profile", "label": "需补充" },
    { "from": "verify", "to": "done", "labels": { "nearStart": "已通过" } }
  ]
}
```

```bash
omg build flow.json -o /tmp/flow.graffle --layout hierarchical-down --json
omg validate /tmp/flow.graffle --json
omg render /tmp/flow.graffle -o /tmp/flow.png --scale 2 --json
```

## 2. 从大纲生成思维导图

```json
{
  "nodes": [
    { "id": "root", "text": "产品发布", "preset": "深灰" },
    { "id": "design", "text": "设计" },
    { "id": "eng", "text": "研发" },
    { "id": "qa", "text": "测试", "preset": "浅橙" },
    { "id": "docs", "text": "文档", "preset": "浅绿" }
  ],
  "edges": [
    { "from": "root", "to": "design" },
    { "from": "root", "to": "eng" },
    { "from": "root", "to": "qa" },
    { "from": "root", "to": "docs" }
  ]
}
```

```bash
omg build outline.json -o /tmp/mindmap.graffle --layout mindmap --json
```

## 3. 修改已有文件（一次持锁完成全部编辑与布局）

先查对象：

```bash
omg info /tmp/flow.graffle --json
```

`ops.json`：

```json
{
  "ops": [
    { "op": "updateShape", "matchText": "验证身份", "text": "核验身份", "fill": "#FDE68A" },
    { "op": "addShape", "text": "结束", "kind": "roundedRectangle", "preset": "浅绿" },
    { "op": "addConnector", "from": "进入工作台", "to": "结束", "label": "完成" },
    { "op": "layout", "type": "mindmap", "root": "开始" }
  ]
}
```

```bash
omg patch /tmp/flow.graffle --ops ops.json --json
omg render /tmp/flow.graffle -o /tmp/flow-v2.png --json
```

## 4. 文件正被 App 打开时

```bash
$ omg patch /tmp/flow.graffle --ops ops.json --json
# exit code 3，stderr:
# {"ok":false,"error":{"code":"LOCKED_BY_CLIENT","message":"文件正被 OhMyGraffle 客户端打开，CLI 只能读取","holder":{...}}}
```

此时：

- **不要**重试写命令、不要删除 `.flow.graffle.omg-lock`、不要结束 App 进程；
- 读命令仍可用：`omg info`、`omg validate`、`omg render`、`omg search`；
- 告诉用户文件正在 OhMyGraffle 中打开，请关闭该文档或让客户端进入只读同步模式后再试。

## 5. CLI 编辑期间 App 打开文件

如果 OhMyGraffle 在 CLI 持有锁时打开了同一文件，App 会显示「只读同步中 · CLI 正在编辑」，并自动跟随文件变化刷新画面。CLI 可以继续用后续 `patch` / `layout` 命令编辑（App 的只读同步是粘性的，不会抢锁）。CLI 结束后，App 横幅变为「只读 · CLI 已结束编辑」，用户可点击「切换为编辑」。
