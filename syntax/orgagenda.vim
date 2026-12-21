syn match @org.agenda.day /^\S\+\s\+\d\+\s\S\+\s\d\d\d\d\>/
syn match @org.agenda.tag /:[^ ]*:$/

hi default link @org.agenda.day Statement
hi default link @org.agenda.time Number
hi default link @org.agenda.calendar.category Comment
hi default link @org.agenda.today @org.bold
hi default link @org.agenda.weekend @org.bold
hi default link @org.agenda.weekend.today @org.bold
hi default link @org.agenda.header Comment
hi default link @org.agenda.category Title
hi default link @org.agenda.file Directory
if &background ==# 'dark'
  hi default @org.agenda.tree guifg=#88C0D0 ctermfg=110
else
  hi default @org.agenda.tree guifg=#416C80 ctermfg=24
endif
hi default link @org.agenda.separator Comment
hi default @org.agenda.tag gui=bold cterm=bold
