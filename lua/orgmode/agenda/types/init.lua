---@class OrgAgendaViewType
---@field group_by_parent? boolean
---@field remove_tags? boolean
---@field render fun(self: OrgAgendaViewType, bufnr:number, current_line?: number): OrgAgendaView
---@field get_lines fun(self: OrgAgendaViewType): OrgAgendaLine | OrgAgendaLine[]
---@field get_line fun(self: OrgAgendaViewType, line_nr: number): OrgAgendaLine | nil
---@field rerender_agenda_line fun(self: OrgAgendaViewType, agenda_line: OrgAgendaLine, headline: OrgHeadline): OrgAgendaLine | nil
---@field view OrgAgendaView
---@field prepare fun(self: OrgAgendaViewType): OrgPromise<OrgAgendaViewType>
---@field redraw? fun(self: OrgAgendaViewType): OrgPromise<OrgAgendaViewType>
---@field redo? fun(self: OrgAgendaViewType): OrgPromise<OrgAgendaViewType>

---@alias OrgAgendaTypes 'agenda' | 'todo' | 'todo_filter' | 'waiting' | 'opportunities' | 'tags' | 'tags_todo' | 'tags_not_done' | 'search'
local todo_filter = require('orgmode.agenda.types.todo_filter')
return {
  agenda = require('orgmode.agenda.types.agenda'),

  todo = require('orgmode.agenda.types.todo'),
  todo_filter = todo_filter,
  waiting = todo_filter,
  cancelled = todo_filter,
  done = todo_filter,
  watch = todo_filter,

  opportunities = require('orgmode.agenda.types.opportunities'),
  tags = require('orgmode.agenda.types.tags'),
  tags_todo = require('orgmode.agenda.types.tags_todo'),
  tags_not_done = require('orgmode.agenda.types.tags_not_done'),
  search = require('orgmode.agenda.types.search'),
}
