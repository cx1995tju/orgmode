# DISABLE_TAG_FILTER 属性实现说明

## 功能概述

为 headline 引入了 `:DISABLE_TAG_FILTER:` 属性，实现了与文件级 `#+DISABLE_FILETAGS_FILTER:` 相同的功能，但作用于单个 headline 级别。

## 实现原理

参考 commit 69cad67 中 `#+DISABLE_FILETAGS_FILTER:` 的实现方式：

### 文件级实现 (#+DISABLE_FILETAGS_FILTER:)
1. **file.lua**: `get_disable_filetags_filter()` 方法读取 `#+DISABLE_FILETAGS_FILTER:` directive
2. **file_headline.lua**: FileHeadline 虚拟对象的 `should_filter_filetags()` 方法判断是否应该过滤
3. **indexed_file_headline.lua**: IndexedFileHeadline 的 `should_filter_filetags()` 方法（索引路径）
4. **tags.lua**: `_headline_matches()` 和 `_index_headline_matches()` 方法中检查过滤条件

### Headline 级实现 (:DISABLE_TAG_FILTER:)
采用相同的架构，将文件级实现映射到 headline 级：

1. **headline.lua**: `get_disable_tag_filter()` 方法读取 `:DISABLE_TAG_FILTER:` property
2. **headline.lua**: `should_filter_tags()` 方法判断是否应该过滤
3. **indexed_headline.lua**: IndexedHeadline 的 `should_filter_tags()` 方法（索引路径）
4. **tags.lua**: `_headline_matches()` 和 `_index_headline_matches()` 方法中检查过滤条件

## 使用方法

### 在 headline 的 property drawer 中设置

```org
#+FILETAGS: PROJECT WORK

* Headline 1 - 禁用所有 tag 过滤
:PROPERTIES:
:DISABLE_TAG_FILTER:
:END:
当在 agenda tags view 中搜索 PROJECT 或 WORK 时，这个 headline 将被过滤掉

* Headline 2 - 禁用特定 tag 过滤
:PROPERTIES:
:DISABLE_TAG_FILTER: PROJECT
:END:
当搜索 PROJECT 时被过滤掉，但搜索 WORK 时会显示

* Headline 3 - 无 DISABLE_TAG_FILTER 属性
继承 PROJECT 和 WORK tags，正常参与 tag 过滤
```

### 属性值规则

- **空值或 t/true**: 禁用所有 headline tags 的过滤
  ```
  :DISABLE_TAG_FILTER:
  :DISABLE_TAG_FILTER: t
  :DISABLE_TAG_FILTER: true
  ```

- **指定 tags**: 只禁用指定 tags 的过滤
  ```
  :DISABLE_TAG_FILTER: PROJECT
  :DISABLE_TAG_FILTER: PROJECT WORK
  ```

- **无属性**: 正常参与 tag 过滤

## 技术细节

### 核心方法

#### Headline:get_disable_tag_filter()
- 使用 memoize 缓存结果
- 返回 nil（无属性）、空数组（全部禁用）或 tag 数组（指定禁用）
- 只读取当前 headline 的 property，不继承

#### Headline:should_filter_tags(search_tags)
- 接收 search query 中的 tags 列表
- 返回 true 表示应该过滤掉（不显示）
- 返回 false 表示正常显示

#### IndexedHeadline:should_filter_tags(search_tags)
- 索引路径的实现
- 处理空值、t、true 作为"全部禁用"
- 解析 tag 字符串作为"指定禁用"

### Agenda Tags View 集成

在 `OrgAgendaTagsType:_headline_matches()` 和 `_index_headline_matches()` 方法中：

```lua
-- For regular headlines, check if headline tags should be filtered
if not headline.is_file_level and headline.should_filter_tags then
  local search_tags = self._cached_search:get_search_tags()
  if headline:should_filter_tags(search_tags) then
    return false  -- 过滤掉
  end
end
```

## 与 FILETAG 过滤的关系

- **#+DISABLE_FILETAGS_FILTER:** 文件级，影响 FileHeadline 虚拟对象
- **:DISABLE_TAG_FILTER:** headline 级，影响实际 headline

两者可以同时使用，实现分层控制：

```org
#+FILETAGS: PROJECT WORK
#+DISABLE_FILETAGS_FILTER: PROJECT  ; 文件级禁用 PROJECT 过滤

* Headline 1
:PROPERTIES:
:DISABLE_TAG_FILTER: WORK  ; headline 级禁用 WORK 过滤
:END:
; 搜索 PROJECT: 文件级允许，headline 级无限制 → 显示
; 搜索 WORK: 文件级无限制，headline 级禁用 → 过滤掉
```

## 测试验证

运行诊断脚本验证实现：

```vim
:lua require('test_disable_tag_filter_diagnostic').run()
```

预期行为：
- Headline 1 (空 DISABLE_TAG_FILTER): 搜索 PROJECT 或 WORK 都被过滤
- Headline 2 (PROJECT): 搜索 PROJECT 被过滤，搜索 WORK 显示
- Headline 3 (无属性): 搜索 PROJECT 或 WORK 都显示

## 文件修改清单

1. **lua/orgmode/files/headline.lua**
   - 添加 `get_disable_tag_filter()` 方法
   - 添加 `should_filter_tags()` 方法

2. **lua/orgmode/files/indexed_headline.lua**
   - 添加 `should_filter_tags()` 方法

3. **lua/orgmode/agenda/types/tags.lua**
   - `_headline_matches()` 中添加 headline 过滤检查
   - `_index_headline_matches()` 中添加 indexed headline 过滤检查

4. **test_disable_tag_filter_feature.org**
   - 测试用例文件

5. **test_disable_tag_filter_diagnostic.lua**
   - 诊断脚本

## 设计一致性

完全遵循 commit 69cad67 的设计模式：

| 文件级实现 | Headline 级实现 | 作用对象 |
|-----------|----------------|---------|
| `#+DISABLE_FILETAGS_FILTER:` | `:DISABLE_TAG_FILTER:` | Directive/Property |
| `OrgFile:get_disable_filetags_filter()` | `Headline:get_disable_tag_filter()` | 读取方法 |
| `FileHeadline:should_filter_filetags()` | `Headline:should_filter_tags()` | 过滤判断 |
| `IndexedFileHeadline:should_filter_filetags()` | `IndexedHeadline:should_filter_tags()` | 索引路径 |
| FileHeadline 虚拟对象 | 实际 Headline | 过滤对象 |

架构对称，代码风格一致，完全符合 orgmode 的设计规范。