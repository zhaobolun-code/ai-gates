# Express 自检

Express 改完后，在同一条回复末尾写一行：只改了切片里的范围；人还没看过就写没看过；不派独立代码审。这一行不是独立代码审核。不另读切片模板。

## 何时使用

- 车道是 Express，改动完成后在同一条回复末尾写上面那一行
- 不派独立代码审核，不写 `hooks-log/cr-stamp.json`
- **若已建分类夹**（`执行中/{短名}/`）：终态仍须 migrate。不强制 `未完成.md`；无 CR / 账本 / 四态。收口见 [doc-windowing.md](./references/doc-windowing.md) §与 Express

## 输出要求

- 同一条末尾一行。不写标题「视同代码审核」，也不用首行 `[developer]` 冒充审核岗
- 人还没看过，就写没看过
- 文件个数、改规则、API、存档、跨模块、止损都不改车道。到档只写建议句

## 与代码审核岗

| 车道 | 代码审核 |
| --- | --- |
| Express | 一行自检，不派独立代码审核 |
| Direct | **不走本清单**（完成 = 隔离 CR，见 [code-reviewer/SKILL.md](./code-reviewer/SKILL.md)） |
| Standard / Full | Read `code-reviewer/SKILL.md` |
