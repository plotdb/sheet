parse-csv = (txt) ->
  # a single line without tab is one cell ( as in Excel / Google Sheets ), not split by comma
  if !/[\t\n\r]/.test(txt) or !Papa? => return [[txt]]
  Papa.parse(txt).data

parent = (n, s, e) ->
  m = n
  while n and n != e => n = n.parentNode # must under e
  if n != e => return null
  # if no selector - we are testing if s is under e.
  if !s => return n
  # must match s selector
  n = m
  while n and n != e and (!n.matches or (n.matches and !n.matches(s))) => n = n.parentNode
  if n == e and (!e.matches or !e.matches(s)) => return null
  return n

idx-to-label = (val) ->
  radix = Math.floor(Math.log( (val + 1) * 25 + 1 ) / Math.log(26)) - 1
  base = ((Math.pow(26, (radix + 1)) - 1) / 25) - 1
  v = val - base
  map = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  ret = ""
  for i from 0 to radix
    c = map.charAt(v % 26)
    ret = c + ret
    v = (v - (v % 26)) / 26
  return ret

label-to-idx = (label) ->
  radix = label.length - 1
  base = ((Math.pow(26, (radix + 1)) - 1) / 25) - 1
  map = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  val = 0
  for i from 0 to radix =>
    idx = map.indexOf(label[i])
    if idx < 0 => throw new Error("incorrect label")
    val = val * 26 + idx
  return val + base

sheet = (opt={}) ->
  @opt = opt
  @root = if typeof(opt.root) == \string => document.querySelector(opt.root) else opt.root
  @evt-handler = {}
  @_ccfg = if typeof(opt.cellcfg) == \function => opt.cellcfg else null
  @_dsp = if typeof(opt.display) == \function => opt.display else null
  @_data = opt.data or []
  @_size = ({row: [], col: []} <<< opt.size){row, col}
  @cls = ({row: [], col: []} <<< opt.class){row, col}
  @_editing = if opt.editing? => !!opt.editing else true
  @dim = col: (opt.{}dim.col or 30), row: (opt.{}dim.row or 30)
  @frozen = ({col: 0, row: 0} <<< (opt.frozen or {})){col, row}
  @idx = ({row: true, col: true} <<< (opt.idx or {})){col, row}
  @fixed = ({col: 0, row: 0} <<< (opt.fixed or {})){col, row}
  @xif = {row: [(if @idx.row => 1 else 0),0,0], col: [(if @idx.col => 1 else 0),0,0]}
  <[row col]>.map (t) ~>
    @xif[t].1 = @xif[t].0 + @fixed[t]
    @xif[t].2 = @xif[t].1 + @frozen[t]
  @fix = {row: @xif.row.2, col: @xif.col.2}

  @pos = col: 0, row: 0
  @scroll-pos = x: 0, y: 0

  @sel = {cut: {}}
  # TODO why we use `les` but not `sel`? figure it out and refactor this
  @les = {}
  @editing = {}
  @dom = Object.fromEntries <[sheet inner caret range edit layout range-cut slide-y slide-x scroll-y scroll-x options]>.map ->
    n = document.createElement(\div)
      ..classList.add it
    [it, n]
  @dom.sheet.setAttribute \tabindex, -1
  @dom.textarea = document.createElement \textarea
  @root.appendChild(@dom.sheet)
  <[inner caret range edit layout range-cut slide-y slide-x scroll-y scroll-x options]>.map ~> @dom.sheet.appendChild @dom[it]
  if !@opt.slider => @dom["slide-x"].style.display = @dom["slide-y"].style.display = \none
  @scrollbar = !!@opt.scrollbar
  @enable-scrolling = if @opt.enable-scrolling? => !!@opt.enable-scrolling else true
  <[x y]>.map ~>
    n = document.createElement(\div)
      ..classList.add \thumb
    @dom["scroll-#it"].appendChild n
    @dom["thumb-#it"] = n
    if !@scrollbar => @dom["scroll-#it"].style.display = \none
  if @scrollbar => @dom.sheet.classList.add \has-scrollbar
  # `.sheet` is a scroll container even at `overflow: hidden`, so the `overscroll-behavior`
  # guarding against swipe back also stops a scroll started over it from reaching the page.
  # while we handle the wheel ourselves that is what we want, but once scrolling is off the
  # sheet has no business holding on to the gesture. see index.styl.
  if !@enable-scrolling => @dom.sheet.classList.add \no-scrolling
  # click-to-interact guard. it covers the grid and hands the wheel back to the page until
  # clicked, so a page scroll passing over the sheet isn't swallowed by it. see index.styl.
  @_guard = if !@opt.guard => null else if typeof(@opt.guard) == \object => @opt.guard else {}
  if @_guard =>
    @dom.guard = document.createElement(\div)
      ..classList.add \sheet-guard
      ..setAttribute \tabindex, 0
    if typeof(@_guard.render) == \function => @_guard.render @dom.guard
    else
      @dom.guard.appendChild document.createElement(\div)
        ..classList.add \hint
        ..textContent = (@_guard.text or "click to interact")
    @dom.sheet.classList.add \has-guard
    @dom.sheet.appendChild @dom.guard
  @dom.edit.appendChild @dom.textarea
  @_init!
  @

sheet.prototype = Object.create(Object.prototype) <<< do
  on: (n, cb) -> @evt-handler.[][n].push cb
  fire: (n, ...v) -> for cb in (@evt-handler[n] or []) => cb.apply @, v
  _init: ->
    for r from 0 til @dim.row => for c from 0 til @dim.col => @add-cell c, r
    @regrid!

    # to prevent grid selection
    @dom.textarea.addEventListener \mousedown, (e) -> e.stopPropagation!
    # picking an option must neither reach the grid ( which would commit what is typed and
    # move the selection ) nor take the focus away from the textarea that holds the keys.
    @dom.options.addEventListener \mousedown, (e) ~>
      e.stopPropagation!
      e.preventDefault!
      if !(n = parent e.target, '.option', @dom.options) => return
      @editing.hi = +n.dataset.idx
      @edited!
      @render-selection!
    @dom.textarea.addEventListener \input, (e) ~>
      if !@editing.on or !@editing.opts => return
      @_opt-filter @dom.textarea.value
    @dom.sheet.addEventListener \contextmenu, (e) ~>
      @fire \menu.on, {evt: e, node: e.target}
      if @_menu-off => return
      @_menu-off = (e) ~>
        if e.type == \keydown and e.keyCode != 27 => return
        document.body.removeEventListener \click, @_menu-off
        document.body.removeEventListener \keydown, @_menu-off
        @_menu-off = null
        @fire \menu.off, {evt: e, node: e.target}
      document.body.addEventListener \click, @_menu-off
      document.body.addEventListener \keydown, @_menu-off

    dom = @dom.sheet
    dom.addEventListener \mousedown, (e) ~>
      # selection should skip right click
      if e.button > 1 => return
      # click ensure focus so textarea == activeElement trick will work in render-selection
      @dom.textarea.focus!
      @edited!
      if !(p = parent (e.target), '.cell', dom) => return
      idx = @index(p){row, col}
      # negative: clicking on idx cell.
      # we use `undefined` to indicate selecting a whole row/col.
      if idx.col < 0 or idx.row < 0 =>
        @les.node = @cell @les.start
        if !(e.shiftKey and @les.start) =>
          @les.start = {col: idx.col >? 0, row: idx.row >? 0}
          @les.node = @cell @les.start
        @les.end =
          col: if idx.col >= 0 => idx.col else undefined
          row: if idx.row >= 0 => idx.row else undefined
        @render-selection!
        return
      if e.shiftKey and @les.start => @les.end = idx
      else
        @les.start = @les.end = idx
        @les.node = p
      @render-selection!
    dom.addEventListener \mousemove, (e) ~>
      # dragging a slider / scrollbar should never touch selection, even if the pointer
      # wanders off the widget and lands on a cell.
      if @_slider.y.on or @_slider.x.on or @_scrolling => return
      if @editing.on or !(e.buttons and (p = parent (e.target), '.cell', dom)) => return
      idx = @index(p){row, col}
      @les.end =
        col: if idx.col >= 0 => idx.col else undefined
        row: if idx.row >= 0 => idx.row else undefined
      @render-selection!
    dom.addEventListener \dblclick, (e) ~>
      if !(p = parent (e.target), '.cell', dom) => return
      @edit {node: p, quick: false}

    _dp = new DOMParser!
    _dparse = -> return _dp.parseFromString it, \text/html

    document.body.addEventListener \paste, (e) ~>
      if !parent(document.activeElement, '.sheet', dom) => return
      if !@les.start => return
      if \text/html in (e.clipboardData.types or []) =>
        # TODO / NOTE don't know why but it doesn't work if we put parseFromString
        # directly here. so anyway we wrap it in `_dparse` first.
        d = _dparse e.clipboardData.getData('text/html')
        data = Array.from(d.querySelectorAll \tr).map (n) ->
          Array.from(n.querySelectorAll 'th,td').map (n) -> n.textContent
      else
        raw = e.clipboardData.getData('text')
        data = parse-csv raw
      @set {row: @les.start.row, col: @les.start.col, data: data, range: true, src: \user}
      if @sel.cut =>
        # NOTE we may need a general `hide-selection` api in the future.
        # at that time, we probably will want integrate this into it.
        s = @_to-text {sel: @sel.cut}
        if s == raw =>
          {sc,ec,sr,er} = @_bound sel: @sel.cut
          for row from sr to er => for col from sc to ec => @set {row, col, data: "", src: \user}
          navigator.clipboard.writeText ''
        @sel.cut = null
        @dom["range-cut"].classList.toggle \show, false

    @dom.textarea.addEventListener \keypress, (e) ~>
      # ctrl+`-`: 189 in keydown, 31 in keypress
      # ctrl+`+`: 187 in keydown, 61 in keypress
      # 67, 88: copy and cut
      if e.keyCode in [31 61 67 88] and (e.metaKey or e.ctrlKey) => return
      if @les.node and !@editing.on =>
        @edit node: @les.node, quick: (if e.keyCode == 13 => false else true)
        # it's an event for toggling editing. don't send a newline into textarea
        if e.keyCode == 13 => e.preventDefault!

    @dom.textarea.addEventListener \keydown, (e) ~>
      code = e.keyCode
      if e.keyCode == 86 and (e.metaKey or e.ctrlKey) => return # handled by paste event
      # if we are currently editing, let OS take care of copy/cut for us.
      if !@editing.on =>
        if e.keyCode == 67 and (e.metaKey or e.ctrlKey) => return @copy!
        if e.keyCode == 88 and (e.metaKey or e.ctrlKey) => return @copy cut: true
      if !@event-in-scope(e) => return
      if code == 8 =>
        if !@les.node => return
        {sc,ec,sr,er} = @_bound!
        data = for row from sr to er => for col from sc to ec => ''
        @set {row: sr, col: sc, data, range: true, src: \user}
        @render!
      if code == 189 and (e.metaKey or e.ctrlKey) => @slice!
      if code == 187 and (e.metaKey or e.ctrlKey) => @insert!
      # up / down walk the option list instead of the grid while it is open.
      if @editing.on and @editing.opts and code in [38 40] =>
        e.stopPropagation!
        e.preventDefault!
        if (len = @editing.list.length) =>
          @editing.hi = if @editing.hi < 0 => (if code == 40 => 0 else len - 1)
          else (@editing.hi + (if code == 40 => 1 else -1) + len) % len
          @_opt-render!
        return

      opt = switch code
      | 37 => {y:  0, x: -1}
      | 38 => {y: -1, x:  0}
      | 39 => {y:  0, x:  1}
      | 40 => {y:  1, x:  0}
      | 9 =>  {y:  0, x:  1}
      | otherwise => null
      if opt =>
        if @editing.on and !@editing.quick => return
        @move(opt <<< {select: e.shiftKey})
        e.stopPropagation!
        e.preventDefault!
        @dom.textarea.focus!  # we need focus to accept key event.

      #@dom.textarea.addEventListener \keydown, (e) ~>
      if @les.node and !@editing.on =>
        # dont enter editing mode for following key code:
        # 37 ~ 40: arrow / 9: tab / 16 18 91 27 17: shift, option, command, esc, ctrl
        if e.keyCode in [37 38 39 40 9 16 18 91 27 17] => return
        if e.keyCode in [31 61 67 88] and (e.metaKey or e.ctrlKey) => return
        @edit node: @les.node, quick: (if e.keyCode == 13 => false else true)
        # it's an event for toggling editing. don't send a newline into textarea
        if e.keyCode == 13 => e.preventDefault!
        return
      if !@editing.on => return
      if e.keyCode == 27 =>
        @edited cancel: true
        e.stopPropagation!
        e.preventDefault!
        @dom.textarea.focus!  # we need focus to accept key event.
        return
      if (e.keyCode == 13 and !(e.altKey or e.metaKey)) =>
        @move {y: 1, x: 0}
        e.stopPropagation!
        e.preventDefault!
        @dom.textarea.focus!  # we need focus to accept key event.
        return
      if e.keyCode == 13 and (e.altKey or e.metaKey) =>
        @dom.textarea.value += \\n
        @dom.layout.textContent = @dom.textarea.value + " "
        lbox = @dom.layout.getBoundingClientRect!
        box = @editing.node.getBoundingClientRect!
        @dom.textarea.style <<<
          width: "#{Math.max(lbox.width, box.width + 1)}px"
          height: "#{Math.max(lbox.height, box.height + 1)}px"

    _obj = @
    @_slider =
      hc: (evt) ->
        box = evt.target.getBoundingClientRect!
        c = box[@t.3] + (box[@t.4] / 2)
        d = @dir * Math.sign(evt[@t.2] - c)
        _obj[if d < 0 => @t.1 else @t.0](1)
        _obj.render-selection!
      hd: (evt) ->
        @ <<< on: true, p: evt[@t.2]
        document.addEventListener \mouseup, (e) ~> @hu e
        document.addEventListener \mousemove, (e) ~> @hm e
      hu: (evt) ->
        @on = false
        document.removeEventListener \mouseup, @hu
        document.removeEventListener \mousemove, @hm
      hm: (evt) ->
        if !@on => return
        d = @p - evt[@t.2]
        u = Math.abs(d)
        u = if u > 500 => 10 else if u > 300 => 5 else if u > 150 => 2 else if u > 100 => 1 else 0.3
        if u < 1 => u = if Math.random! < u => 1 else 0
        v = Math.sign(d) * @dir * u
        if v > 0 => _obj[@t.1] v
        if v < 0 => _obj[@t.0] v
        _obj.render-selection!
    @_slider.y = {n: \slide-y, on: false, p: 0, t: <[_mu _md clientY y height]>, dir: -1} <<< @_slider{hd, hu, hm, hc}
    @_slider.x = {n: \slide-x, on: false, p: 0, t: <[_mr _ml clientX x width]>, dir: 1} <<< @_slider{hd, hu, hm, hc}

    <[x y]>.map (n) ~>
      @dom[@_slider[n].n].addEventListener \mousedown, (e) ~> @_slider[n].hd e
      @dom[@_slider[n].n].addEventListener \click, (e) ~> @_slider[n].hc e

    if @scrollbar =>
      <[x y]>.map (n) ~>
        @dom["scroll-#n"].addEventListener \mousedown, (e) ~>
          e.preventDefault!
          e.stopPropagation!
          if e.target == @dom["thumb-#n"] => return @_scroll-drag n, e
          # clicking on the track pages toward the clicked side.
          [t, cl] = if n == \y => [\row, \clientY] else [\col, \clientX]
          box = @dom["thumb-#n"].getBoundingClientRect!
          info = @_scroll-info t
          d = if e[cl] < box[if n == \y => \top else \left] => -1 else 1
          @_scroll-to t, (@pos[t] + d * (info.vis >? 1)), info
      # thumb size depends on how many cells are visible, which changes on resize.
      if window.ResizeObserver? =>
        @_ro = new ResizeObserver (~> @render-scrollbar!)
        @_ro.observe @dom.sheet

    document.addEventListener \wheel, ((e) ~>
      # we should block wheel event only if target element is under sheet.
      # however, some scenarios may trigger swipe back gesture of browser:
      #  - container with overflow: hidden, or container which has scrolled to the leftmost position.
      #  - in limited region while the gesture has been activated once in other unlimited regions
      #    - this is true even if user reload the page after acitvated the gesture. wtf!
      # this can be prevented by calling preventDefault over every wheel event, but it may cause issues in:
      #  - other scrollable
      #  - outside sheet area
      # for now we only find a way to make it okay:
      #  - always preventDefault for horizontal scrolling if document.body is the target.
      # this may affect the host document so we make it configurable by user, and by default enabled.
      inscope = @event-in-scope(e)
      if !@enable-scrolling => return
      # a long option list scrolls on its own.
      if @dom.options.contains e.target => return
      # while the guard is armed the gesture is not ours at all - not even the scroll lock.
      if @_guard-armed => return
      if (!(@opt.scroll-lock?) or @opt.scroll-lock) => # if scroll-lock is enabled
        if Math.abs(e.deltaX) > Math.abs(e.deltaY) => # and it's horizontal scrolling
          if inscope or e.target == document.body => # and is in interested region
            e.preventDefault!
      if !inscope => return false
      spos = @scroll-pos
      [dx, dy] = [e.deltaX, e.deltaY]
      # shift + wheel means horizontal scrolling. some browsers ( e.g., chrome on macOS )
      # already translate it into deltaX for us, so we only do it when it's not translated.
      # this matters for mouse with vertical wheel only, which is common on windows.
      if e.shiftKey and Math.abs(dy) > Math.abs(dx) => [dx, dy] = [dy, 0]
      [dx, dy] = if Math.abs(dx) > Math.abs(dy) => [dx, 0] else [0, dy]
      [ox, oy] = [spos.x, spos.y]
      spos.x += dx / 30
      spos.y += dy / 30
      dx = Math.round(spos.x) - Math.round(ox)
      dy = Math.round(spos.y) - Math.round(oy)
      if dy > 0 => @_md dy
      else if dy < 0 => @_mu dy
      else if dx > 0 => @_mr dx
      else if dx < 0 => @_ml dx
      @render-selection!
      # the two lines below would hand the scroll back to the page once we run out of
      # cells to move through. they stay off on purpose, and this is not unfinished work:
      # reaching the edge of the sheet and having the page slip away underneath the same
      # gesture is worse than simply stopping. while scrolling is enabled the gesture
      # belongs to the sheet from beginning to end.
      #
      # if we want to overscroll
      # if @pos.row == 0 and e.deltaY < 0 => return
      # if @pos.col == 0 and e.deltaX < 0 => return
      #
      # so we still preventDefault here, unconditionally, and the page stays put.
      # `enableScrolling: false` is the other half of this: it says the gesture is not
      # ours at all, and then the page should have it - see the `no-scrolling` class.
      e.preventDefault!
    ), {passive: false}

    @render-scrollbar!
    @_init-guard!

  # guard is armed from the start and disarmed by a click on it. leaving the sheet re-arms
  # it after `delay`, so the pointer merely crossing it on the way elsewhere doesn't lock
  # the sheet back up mid-interaction. touch gets no mouseleave, hence the tap-outside path.
  _init-guard: ->
    if !@_guard => return
    delay = if @_guard.delay? => @_guard.delay else 2000
    disarm = (e) ~>
      e.preventDefault!
      e.stopPropagation!
      @guard false
    rearm = ~>
      if @_guard-timer => clearTimeout @_guard-timer
      @_guard-timer = setTimeout (~> @guard true), delay
    @dom.guard.addEventListener \click, disarm
    @dom.guard.addEventListener \keydown, (e) ~>
      if e.keyCode == 13 or e.keyCode == 32 => disarm e
    @dom.sheet.addEventListener \mouseleave, rearm
    @dom.sheet.addEventListener \mouseenter, ~>
      if !@_guard-timer => return
      clearTimeout @_guard-timer
      @_guard-timer = null
    document.addEventListener \pointerdown, ((e) ~>
      if @guard! or @event-in-scope(e) => return
      rearm!
    ), {passive: true}
    @guard true

  guard: (v) ->
    if !(v?) => return !!@_guard-armed
    if !@_guard => return
    if @_guard-timer =>
      clearTimeout @_guard-timer
      @_guard-timer = null
    @_guard-armed = v = !!v
    @dom.sheet.classList.toggle \guarded, v
    # an armed guard gives the wheel to the page, the same way `enableScrolling: false` does.
    @dom.sheet.classList.toggle \no-scrolling, (v or !@enable-scrolling)
    @fire \guard, v

  select: (o) ->
    if !arguments.length =>
      ret = {}
      if !@les.start => return null
      ret.col = @les.start.col
      ret.row = @les.start.row
      if !@les.end => ret <<< colspan: 1, rowspan: 1; return ret
      if !@les.end.col? => delete ret.col else ret.colspan = @les.end.col - ret.col + 1
      if !@les.end.row? => delete ret.row else ret.rowspan = @les.end.row - ret.row + 1
      return ret
    @les = {}
    if o =>
      @les = {start: {col: 0, row: 0}, end: {}}
      if o.row? =>
        @les.start.row = o.row
        @les.end.row = o.row + (if o.rowspan => (that >? 1) else 1) - 1
      if o.col? =>
        @les.start.col = o.col
        @les.end.col = o.col + (if o.colspan => (that >? 1) else 1) - 1
    @render-selection!
    return

  _bound: (o={}) ->
    sel = o.sel or @les
    [p1, p2] = [sel.start, sel.end]
    # TODO is this a good return value?
    if !(p1 and p2) => return {sc: 0, ec: 0, sr: 0, er: 0}
    [sc, ec] = if p1.col < p2.col or !p2.col? => [p1.col, p2.col] else [p2.col, p1.col]
    [sr, er] = if p1.row < p2.row or !p2.row? => [p1.row, p2.row] else [p2.row, p1.row]
    if !o.defined? or o.defined =>
      # `sc to ec` / `sr to er` are inclusive, so we need the last index rather than the
      # size. an empty sheet gives -1 here, which makes those loops no-op as it should.
      if !ec? => ec = (@_data-size \col) - 1
      if !er? => er = (@_data-size \row) - 1
    return {sc, ec, sr, er}

  _to-text: ({sel}) ->
    if !(sel and sel.start) => return ''
    {sc, ec, sr, er} = @_bound {sel}
    # a single cell on one line copies as its bare text, matching how a single line is pasted
    if sc == ec and sr == er and typeof(v = @_data[][sr][sc]) != \object =>
      if !/[\t\n\r]/.test(v = '' + (v ? '')) => return v
    c = []
    for row from sr to er =>
      r = []
      for col from sc to ec =>
        if !(content = @_data[][row][col])? => content = ''
        # TODO advanced content support
        if typeof(content) == \object => continue
        content = '' + content
        # quote only when needed
        r.push(if /[\t\n\r",]/.test(content) => '"' + content.replace(/"/g,'""') + '"' else content)
      c.push r.join(\\t)
    s = c.join(\\n)
    return s

  copy: (o={}) ->
    if !@les.start => return
    s = @_to-text {sel: @les}
    navigator.clipboard.writeText s
    if o.cut =>
      @sel.cut = start: @les.start, end: @les.end
      @render-selection @sel.cut, {cut: true}

  event-in-scope: (e) -> (parent e.target, '.sheet', @dom.sheet) == @dom.sheet

  size: ->
    if !it? => return @_size
    @_size = ({row: [], col: []} <<< it){row, col}
    @regrid!

  # grid template for one axis: the index / fixed tracks, then the frozen ones, then the
  # scrolling rest. note that `repeat(0, ...)` is invalid CSS and takes the whole
  # declaration down with it, leaving every track auto sized - so the first segment is
  # emitted only when it holds anything, which is not the case for an axis with neither
  # an index nor a fixed track. padding it to `repeat(1, ...)` is not a fix: the track
  # count must match the number of cells per line, and a spare track at the front shifts
  # every cell one place over and wraps the line.
  _template: (t) ->
    [
      (if @xif[t].1 > 0 => "repeat(#{@xif[t].1}, max-content)" else '')
      [0 til @frozen[t]].map(~> @_size[t][it] or "max-content").join(' ')
      [@xif[t].2 til @dim[t]].map(~> @_size[t][it + @pos[t] - @xif[t].1] or "max-content").join(' ')
    ].filter(-> it).join(' ')

  regrid: ->
    @dom.inner.style.gridTemplateColumns = @_template \col
    @dom.inner.style.gridTemplateRows = @_template \row

  # number of scrollable ( that is, non idx / fixed / frozen ) cells visible in viewport.
  # it's not @dim - fix since @dim is the size of the rendered window, which may be
  # larger than what the sheet element can actually show.
  _viewport: ->
    sbox = @dom.sheet.getBoundingClientRect!
    inner = @dom.inner
    ret = {row: 0, col: 0}
    for y from @xif.row.2 til @dim.row =>
      if !(n = inner.childNodes[y * @dim.col]) => break
      if n.getBoundingClientRect!.top >= sbox.bottom => break
      ret.row++
    for x from @xif.col.2 til @dim.col =>
      if !(n = inner.childNodes[x]) => break
      if n.getBoundingClientRect!.left >= sbox.right => break
      ret.col++
    ret

  # size of the actual data. note that we can't simply take @_data.length for rows, since
  # rendering a cell out of range creates an empty row via the `[]` operator, which makes
  # @_data grow as we scroll.
  # note that @_data may be sparse ( scrolling far away leaves holes behind ), so we can't
  # use Math.max.apply over a mapped array here - holes turn into undefined and give NaN.
  _data-size: (t) ->
    if t == \col =>
      ret = 0
      for r in @_data => if r and r.length > ret => ret = r.length
      return ret
    i = @_data.length
    while i > 0 and !(@_data[i - 1] or []).length => i--
    i

  # scrolling is index based ( we move by cells, not by pixels ) so the scrollbar is too.
  # the grid has no hard boundary when moving down / right - we can always scroll into
  # empty cells - so we bound the scrollbar to the data plus one page. taking the current
  # position into account instead would make the thumb shrink forever as we scroll.
  # going beyond the bound is still allowed; the thumb just sticks to the end.
  _scroll-info: (t) ->
    vis = @_viewport![t]
    total = @_data-size t
    {vis, total, extent: total + vis, max: total}

  _scroll-to: (t, v, info) ->
    info ?= @_scroll-info t
    v = Math.round(v) <? info.max >? 0
    if v == @pos[t] => return
    @goto (if t == \row => {row: v} else {col: v})

  _scroll-metric: (n, info) ->
    dim = if n == \y => \height else \width
    len = @dom["scroll-#n"].getBoundingClientRect![dim]
    if !(len > 0) or !(info.extent > 0) => return null
    size = (len * (info.vis / info.extent)) >? 20 <? len
    {dim, len, size, span: len - size}

  _scroll-drag: (n, evt) ->
    [t, cl] = if n == \y => [\row, \clientY] else [\col, \clientX]
    info = @_scroll-info t
    if !(m = @_scroll-metric n, info) => return
    if m.span <= 0 or info.max <= 0 => return
    # @pos may sit beyond the bound. clamp it so dragging back doesn't jump.
    [base, start] = [evt[cl], (@pos[t] <? info.max)]
    hm = (e) ~> @_scroll-to t, (start + ((e[cl] - base) / m.span) * info.max), info
    hu = (e) ~>
      @_scrolling = false
      @dom["scroll-#n"].classList.remove \active
      document.removeEventListener \mousemove, hm
      document.removeEventListener \mouseup, hu
    @_scrolling = true
    @dom["scroll-#n"].classList.add \active
    document.addEventListener \mousemove, hm
    document.addEventListener \mouseup, hu

  render-scrollbar: ->
    if !@scrollbar => return
    [[\row, \y, \top], [\col, \x, \left]].map ([t, n, side]) ~>
      [track, thumb] = [@dom["scroll-#n"], @dom["thumb-#n"]]
      info = @_scroll-info t
      if !(m = @_scroll-metric n, info) =>
        track.classList.add \idle
        return
      # nothing to scroll - keep the track but make it clear it's inactive.
      track.classList.toggle \idle, (info.max <= 0)
      thumb.style[m.dim] = "#{m.size}px"
      thumb.style[side] = "#{(if info.max <= 0 => 0 else m.span * ((@pos[t] / info.max) <? 1))}px"

  add-cell: (x, y) ->
    div = document.createElement \div
    @dom.inner.insertBefore div, @dom.inner.childNodes[y * @dim.col + x]
    @_content {x, y, n: div}

  set: ({row, col, data, range, src}) ->
    if !range =>
      if src and @_ccfg and @_ccfg({row, col, type: \readonly}) => return
      if src => data = @_resolve data, {row, col}
      touched = true
      @_data[][row][col] = data
      @_content {y: row - @pos.row + @xif.row.1, x: col - @pos.col + @xif.col.1}
    else
      touched = false
      data = JSON.parse(JSON.stringify data)
      for r from 0 til data.length => for c from 0 til data[r].length =>
        if src and @_ccfg and @_ccfg({row: row + r, col: col + c, type: \readonly}) =>
          data[r][c] = @_data[][r + row][c + col]
          continue
        touched = true
        data[r][c] = @_resolve data[r][c], {row: row + r, col: col + c}
        @_data[][r + row][c + col] = data[r][c]
        @_content {y: r + row - @pos.row + @xif.row.1, x: c + col - @pos.col + @xif.col.1}
    if touched => @fire \change, {row, col, data, range: !!range}

  # re-render cell with the content they suppose to have
  # which data a rendered cell shows depends on where we are and what is frozen, so this
  # is the one place that translation lives. `row` / `col` are the data coordinate the
  # cell addresses - the idx band has none of its own, yet still needs one to know which
  # row / col it labels, so we give it the coordinate of the line it sits on.
  _coord: (x, y) ->
    # a frozen cell stays put on its axis, so what it shows doesn't shift with @pos.
    [fc, fr] = [x < @xif.col.2, y < @xif.row.2]
    ret =
      x: x, y: y
      col: (if fc => 0 else @pos.col) + x - @xif.col.1
      row: (if fr => 0 else @pos.row) + y - @xif.row.1
      frozen: {col: fc, row: fr}
    if x < @xif.col.0 or y < @xif.row.0 =>
      axis = if x >= @xif.col.0 => \col else if y >= @xif.row.0 => \row else null
      return ret <<< {type: \idx, axis: axis, className: "cell idx"}
    if x < @xif.col.1 or y < @xif.row.1 => return ret <<< {type: \fixed, className: "cell fixed"}
    ret <<< do
      type: \cell
      className: if fc and fr => "cell frozen fixed" else if fc or fr => "cell frozen" else "cell"

  # apply the `format` from cellcfg. numbers only, for now.
  _format: (v, {row, col}) ->
    if !@_ccfg or sheet._d3warning or isNaN(parseFloat v) => return v
    if !(fc = @_ccfg {type: \format, row: row, col: col}) => return v
    if d3? and d3.format => return d3.format(fc)(v)
    console.warn "[@plotdb/sheet] cell format provided yet d3.format not available. skip formatting."
    sheet._d3warning = true
    return v

  # a cell may show something other than the value it stores. this is the one place that
  # translation happens, so whatever does so - number formatting today, formulas later -
  # has a single place to hook into, and everything that needs the shown value ( editing
  # excluded, which wants the raw one ) gets the same answer.
  # `display` runs first and `format` applies to whatever it returns, so a computed value
  # still gets formatted. note that `raw` may be undefined for a cell holding no data.
  # a cell with options shows the label of the option it holds, and that is final - neither
  # `display` nor `format` touches it. a value matching no option falls through to them.
  _display: (raw, {row, col}) ->
    if (opts = @_options {row, col}) and (o = @_match opts, raw, true) => return o.label
    v = if !@_dsp => raw else @_dsp {raw: raw, row: row, col: col}
    @_format v, {row, col}

  # options from cellcfg, normalized to [{value, label}]. null for a cell without any.
  _options: ({row, col}) ->
    if !@_ccfg => return null
    if !(Array.isArray(o = @_ccfg {type: \options, row: row, col: col}) and o.length) => return null
    o.map ->
      if it? and typeof(it) == \object => {value: it.value, label: (if it.label? => it.label else it.value)}
      else {value: it, label: it}

  # option for `v`: by value, then by label, then either one ignoring case and surrounding
  # space - which is what a value typed or pasted from elsewhere tends to look like.
  # stored data is matched by value only ( `strict` ), it is supposed to be one.
  _match: (opts, v, strict) ->
    if !(v?) or typeof(v) == \object or (s = '' + v) == '' => return null
    if (o = opts.find -> '' + it.value == s) or strict => return o
    if (o = opts.find -> '' + it.label == s) => return o
    s = s.trim!toLowerCase!
    opts.find -> ('' + it.value).toLowerCase! == s or ('' + it.label).toLowerCase! == s

  # what user input ( typing, pasting ) stores in a cell with options: the value of the
  # option it names. anything else is kept as is - it renders with an `invalid` class.
  _resolve: (v, c) ->
    if !(opts = @_options c) or !(o = @_match opts, v) => return v
    o.value

  # re-render cell with the content they suppose to have
  _content: ({x, y, n}) ->
    if !n and !(n = @dom.inner.childNodes[x + y * @dim.col]) => return
    c = @_coord x, y
    content = if c.type == \idx =>
      # cells in the fixed band carry no label - there is no line number for them.
      if c.axis == \row => (if y < @xif.row.1 => " " else c.row + 1)
      else if c.axis == \col => (if x < @xif.col.1 => " " else idx-to-label c.col)
      else ""
    else if c.type == \fixed => ""
    else @_display @_data[][c.row][c.col], c
    if !(content?) => content = ""

    clsext = if c.type == \idx => '' else
      ((@cls.col[c.col] or '') + ' ' + (@cls.row[c.row] or ''))
    clsopt = (if !@_ccfg => '' else @_ccfg {type: \class, row: c.row, col: c.col}) or ''
    clsopts = if c.type != \cell or !(opts = @_options c) => ''
    else
      raw = @_data[c.row][c.col]
      "has-options" + (if !(raw?) or raw == '' or @_match(opts, raw, true) => '' else ' invalid')
    n.className = [ c.className, clsext, clsopt, clsopts ].filter(->it.trim!).join(' ').trim!

    # TODO support advanced content
    if typeof(content) == \object =>
      if content.type == \dom =>
        n.textContent = ""
        n.appendChild content.node
    else n.textContent = content

  # move down
  _md: (mag = 1) ->
    inner = @dom.inner
    mag = Math.round Math.abs mag
    start = (mag - (@dim.row - @fix.row)) >? 0
    for j from start til mag => for i from 0 til @dim.col =>
      idx = (@dim.col * @fix.row)
      if !inner.childNodes[idx] => break
      inner.removeChild(inner.childNodes[idx])
    for j from start til mag =>
      for i from 0 til @dim.col =>
        n = document.createElement \div
        @_content {x: i, y: (@dim.row + j), n}
        inner.appendChild(n)
    @pos.row += mag
    @render-scrollbar!

  _mu: (mag = 1) ->
    inner = @dom.inner
    if @pos.row <= 0 => return
    mag = Math.round Math.abs mag
    if mag >= @pos.row => mag = @pos.row
    start = (mag - (@dim.row - @xif.row.2)) >? 0
    for j from start til mag => for i from 0 til @dim.col =>
      if !inner.childNodes.length => break
      inner.removeChild(inner.childNodes[inner.childNodes.length - 1])
    @pos.row -= mag
    for j from start til mag =>
      for i from 0 til @dim.col =>
        n = document.createElement \div
        @_content {x: i, y: j + @xif.row.2, n}
        inner.insertBefore(n, inner.childNodes[i + (j - start) * @dim.col + (@dim.col * @xif.row.2)])
    @render-scrollbar!

  _mr: (mag = 1) ->
    inner = @dom.inner
    mag = Math.round Math.abs mag
    start = (mag - (@dim.col - @fix.col)) >? 0
    for j from start til mag =>
      for i from 0 til @dim.row =>
        inner.removeChild(inner.childNodes[i * @dim.col + @fix.col])
        n = document.createElement \div
        @_content {x: @dim.col + j, y: i, n}
        inner.insertBefore(n, inner.childNodes[(i + 1) * @dim.col - 1])
    @pos.col += mag
    @regrid!
    @render-scrollbar!

  _ml: (mag = 1) ->
    inner = @dom.inner
    mag = Math.round Math.abs mag
    if mag >= @pos.col => mag = @pos.col
    if @pos.col <= 0 or mag <= 0 => return
    start = (mag - (@dim.col - @xif.col.2)) >? 0
    @pos.col -= mag
    for j from start til mag =>
      for i from 0 til @dim.row =>
        inner.removeChild(inner.childNodes[(i + 1) * @dim.col - 1])
        n = document.createElement \div
        @_content {x: j + @xif.col.2, y: i, n}
        inner.insertBefore(n, inner.childNodes[i * @dim.col + @xif.col.2 + j - start])
    @regrid!
    @render-scrollbar!

  goto: (opt={row: 0, col: 0}) ->
    @pos <<< opt
    @regrid!
    @render!

  render:  ->
    for y from 0 til @dim.row => for x from 0 til @dim.col => @_content {x, y}
    @render-selection!
    @render-scrollbar!

  move: (opt = {}) ->
    if @editing.on => @edited!
    if !(opt.node = @les.node) => return
    if !(node = @cell opt) => return
    idx = @index(node)
    box = node.getBoundingClientRect!
    sbox = @dom.sheet.getBoundingClientRect!
    if box.x + box.width > sbox.x + sbox.width => @_mr 1
    if box.y + box.height > sbox.y + sbox.height => @_md 1
    if idx.x <= @frozen.col => ( if @pos.col > 0 => @_ml 1 else if idx.x <= 0 => return )
    if idx.y <= @frozen.row => ( if @pos.row > 0 => @_mu 1 else if idx.y <= 0 => return )
    if !(node = @cell opt) and !(node = @cell idx{col, row}) => return

    @les.node = node
    if opt.select =>
      ns = @index(node){col, row}
      # we use @les.start = @les.end below, which makes it the same object
      # since we may change them separatedly here, we have to ensure that they are different.
      # TODO the better way is to always give start/end a different object
      #      we shall do this in the future.
      if @les.end == @les.start => @les.end = JSON.parse(JSON.stringify(@les.start))
      # undefined = the whole col/row is selected, thus:
      #  - for lower bound, `undefined` = always larger
      #  - for upper bound, it doesn't have to be checked.
      # extending lower bound
      if ns.col < @les.start.col and (ns.col < @les.end.col or !(@les.end.col?)) =>
        (if @les.start.col > @les.end.col => @les.end else @les.start).col = ns.col
      if ns.row < @les.start.row and (ns.row < @les.end.row or !(@les.end.row?)) =>
        (if @les.start.row > @les.end.row => @les.end else @les.start).row = ns.row
      # extending upper bound
      if ns.col > @les.start.col and (ns.col > @les.end.col) =>
        (if @les.start.col < @les.end.col => @les.end else @les.start).col = ns.col
      if ns.row > @les.start.row and (ns.row > @les.end.row) =>
        (if @les.start.row < @les.end.row => @les.end else @les.start).row = ns.row
    else
      @les.start = @les.end = @index(node){col, row}
    @render-selection!

  edit: ({node, quick}) ->
    if !@_editing => return
    idx = @index node
    if !idx or idx.col < 0 or idx.row < 0 => return
    if @_ccfg and @_ccfg {row: idx.row, col: idx.col, type: \readonly} => return

    # a cell may render something other than what it stores ( a formatted number, for one ),
    # so editing must start from the raw value in @_data instead of what's on screen.
    # objects ( advanced content ) have no textual form - fall back to what's rendered.
    raw = (@_data[idx.row] or [])[idx.col]
    # with options we edit by label - the value is only what gets stored.
    opts = @_options idx
    cur = if opts => @_match opts, raw, true else null
    raw = (
      if !raw? => ''
      else if cur => '' + cur.label
      else if typeof(raw) == \object => (node.textContent or '')
      else '' + raw
    )

    @editing <<< {node, quick, on: true, opts: opts}
    @dom.layout.textContent = raw
    lbox = @dom.layout.getBoundingClientRect!
    box = node.getBoundingClientRect!
    rbox = @dom.sheet.getBoundingClientRect!
    [sx,sy] = [@dom.sheet.scrollLeft, @dom.sheet.scrollTop]
    @dom.edit.style <<<
      left: "#{box.x - rbox.x + sx - 2}px"
      top: "#{box.y - rbox.y + sy - 2}px"
      width: "fit-content"
      height: "fit-content"
    @dom.edit.classList.toggle \show, true
    @dom.textarea.style <<<
      width: "#{Math.max(lbox.width, box.width + 1)}px"
      height: "#{Math.max(lbox.height, box.height + 1)}px"
    @dom.textarea.value = v = (if quick => '' else raw)
    @dom.textarea.focus!
    @dom.textarea.setSelectionRange v.length, v.length
    if opts =>
      # nothing is picked until the user says so: clicking away right after opening the
      # list keeps the cell as it was, rather than storing whichever option comes first.
      @editing <<< list: opts, hi: (if cur => opts.indexOf(cur) else -1)
      @_opt-render!

  # narrow the option list down to what is typed. the best match gets picked, so typing
  # `g` then enter is all it takes.
  _opt-filter: (txt) ->
    e = @editing
    s = (txt or '').trim!toLowerCase!
    has = (o, f) -> ('' + o.label).toLowerCase![f](s) or ('' + o.value).toLowerCase![f](s)
    e.list = if !s => e.opts else e.opts.filter -> has it, \includes
    e.hi = if !s => -1 else
      i = e.list.findIndex -> ('' + it.label).toLowerCase! == s or ('' + it.value).toLowerCase! == s
      if i >= 0 => i else if (i = e.list.findIndex -> has it, \startsWith) >= 0 => i else if e.list.length => 0 else -1
    @_opt-render!

  _opt-render: ->
    [e, n] = [@editing, @dom.options]
    n.textContent = ''
    if !(e.on and e.opts and e.list.length) => return n.classList.toggle \show, false
    e.list.map (o, i) ~>
      n.appendChild document.createElement(\div)
        ..className = "option" + (if i == e.hi => " active" else "")
        ..dataset.idx = i
        ..textContent = o.label
    n.classList.toggle \show, true
    # below the cell, or above it if the sheet ends before the list does.
    box = e.node.getBoundingClientRect!
    rbox = @dom.sheet.getBoundingClientRect!
    [sx, sy] = [@dom.sheet.scrollLeft, @dom.sheet.scrollTop]
    n.style <<< left: "#{box.x - rbox.x + sx - 2}px", minWidth: "#{box.width + 4}px"
    h = n.offsetHeight
    below = rbox.bottom - box.bottom
    n.style.top = if below < h and box.top - rbox.top > below => "#{box.top - rbox.top + sy - h - 2}px"
    else "#{box.bottom - rbox.top + sy + 2}px"
    # keep the picked one in view. not scrollIntoView, which may scroll the page as well.
    if (a = n.childNodes[e.hi]) =>
      if a.offsetTop < n.scrollTop => n.scrollTop = a.offsetTop
      else if a.offsetTop + a.offsetHeight > n.scrollTop + n.clientHeight =>
        n.scrollTop = a.offsetTop + a.offsetHeight - n.clientHeight

  edited: (opt = {}) ->
    if !@editing.on => return
    if !opt.cancel =>
      e = @editing
      v = if e.opts and e.hi >= 0 and e.list[e.hi] => e.list[e.hi].value else (@dom.textarea.value or '')
      @set {row: @les.start.row, col: @les.start.col, data: v, src: \user}
    @dom.edit.classList.toggle \show, false
    @editing <<< node: null, on: false, opts: null, list: null, hi: -1
    @_opt-render!

  index: (node) ->
    idx = Array.from(@dom.inner.childNodes).indexOf(node)
    if idx < 0 => return null
    x = idx % @dim.col
    c = @_coord x, ((idx - x) / @dim.col)
    # the idx / fixed band addresses no data on its axis. we mark that with -1.
    return {
      x: c.x, y: c.y
      col: (if c.x < @xif.col.1 => -1 else c.col)
      row: (if c.y < @xif.row.1 => -1 else c.row)
    }

  cell: (opt = {}) ->
    r = opt.roughly
    if opt.col? or opt.row? =>
      if opt.col < @frozen.col => x = opt.col
      else if opt.col - @pos.col < @frozen.col =>
        if r => x = @frozen.col else return null
      else x = (opt.col - @pos.col)
      if opt.row < @frozen.row => y = opt.row
      else if opt.row - @pos.row < @frozen.row =>
        if r => y = @frozen.row else return null
      else y = (opt.row - @pos.row)
      [x, y] = [x + @xif.col.1, y + @xif.row.1]
      if x < 0 or y < 0 or x >= @dim.col or y >= @dim.row => return null
      return @dom.inner.childNodes[y * @dim.col + x]
    else
      base = if opt.node => @index(opt.node) else {y: 0, x: 0}
      if !base => return #throw new Error("node not found in sheet")
      y = base.y + (opt.y or 0)
      x = base.x + (opt.x or 0)
      return @dom.inner.childNodes[y * @dim.col + x]

  editing: (v) ->
    return if !(v?) => @_editing
    else @_editing = !!v

  render-selection: (sel, o = {}) ->
    if !sel => sel = @les
    if !sel.start =>
      @dom.caret.classList.toggle \show, false
      @dom.range.classList.toggle \show, false
      return
    {sc,ec,sr,er} = @_bound defined: false, sel: sel
    rbox = @dom.inner.getBoundingClientRect!
    c0 = @cell({col: @pos.col + @frozen.col, row: @pos.row + @frozen.row})
    c1 = @cell {col: sc, row: sr, roughly: true}
    c2 = @cell {col: sc, row: er, roughly: true}
    c3 = @cell {col: ec, row: sr, roughly: true}
    c4 = @cell {col: ec, row: er, roughly: true}
    c5 = @cell {col: @pos.col + @dim.col - 2, row: @pos.row + @dim.row - 2}
    [b0,b1,b2,b3,b4,b5] = [c0,c1,c2,c3,c4,c5].map -> if it => it.getBoundingClientRect! else null
    b0 <<< {width: 0, height: 0}
    x1 = (b1 or b2 or (if sc > @pos.col => b5 else b0)).x - rbox.x
    y1 = (b1 or b3 or (if sr > @pos.row => b5 else b0)).y - rbox.y
    col-out = ec - @pos.col < 0
    row-out = er - @pos.row < 0
    x2 = (b3 or b4 or b5 or b0).x + (if col-out => 0 else (b3 or b4 or b5 or b0).width) - rbox.x
    y2 = (b2 or b4 or b5 or b0).y + (if row-out => 0 else (b2 or b4 or b5 or b0).height) - rbox.y
    w = x2 - x1 + 1
    h = y2 - y1 + 1

    if !ec? => w = @root.getBoundingClientRect!width
    if !er? => h = @root.getBoundingClientRect!height

    # use current node or selection start node
    # we original used `@cell(sel.start)` but it doesn't work
    # for cursor moving with keyboard while shift is pressed.
    snode = @les.node
    sbox = if !snode => null else snode.getBoundingClientRect!

    dom = if o.cut => @dom["range-cut"] else @dom.range
    dom.style <<<
      left: "#{x1}px"
      top: "#{y1}px"
      width: "#{w}px"
      height: "#{h}px"
    dom.classList.toggle \show, true
    if !o.cut =>
      if sbox =>
        @dom.caret.style <<<
          left: "#{sbox.x - rbox.x - 1}px"
          top: "#{sbox.y - rbox.y - 1}px"
          width: "#{(if col-out => 0 else sbox.width) + 2}px"
          height: "#{(if row-out => 0 else sbox.height) + 2}px"
          zIndex: (
            if sel.start.row + @xif.row.1 < @xif.row.2 and sel.start.col + @xif.col.1 < @xif.col.2 => 101
            else if sel.start.row + @xif.row.1 < @xif.row.2 or sel.start.col + @xif.col.1 < @xif.col.2 => 20
            else 15
          )
      @dom.caret.classList.toggle \show, !!sbox

    # for each render-selection, we refocus textarea so it can accept new keystroke immediately
    # not sure why occasionally textarea loses focus. add a setTimeout seems to resolve this issue.
    # - to reproduce: remove setTimeout, click on random cell, try pressing right arrow key.
    #   sometimes selection moves, sometimes not.
    # - perhaps this is because we do render-selection in mousedown,
    #   and click event send focus to clicked element. if this is the case,
    #   we may need to prevent refocusing once textarea.focus is on going. TODO
    # - preventScroll: true is required to prevent scrolling
    #   when we simply call data to update data without user interaction.
    # additionally, we compare if dom.textarea == activeElement
    # because if render-selection force focus textarea each time,
    # there will be race condition and inconsistent behavior when there are multiple sheets.
    if @dom.textarea == document.activeElement =>
      setTimeout (~> @dom.textarea.focus preventScroll: true), 0

  data: ->
    if !(it?) => return @_data
    @_data = it
    @render!

  sort: (o={}) ->
    {sc,ec,sr,er} = @_bound defined: false
    d = @_data.map (d,i) -> {d,i}
    d.sort (a,b) ~>
      if a.i < @frozen.row => if b.i >= @frozen.row => return -1
      if b.i < @frozen.row => if a.i >= @frozen.row => return 1
      a = if isNaN(+a.d[sc]) => a.d[sc] else +a.d[sc]
      b = if isNaN(+b.d[sc]) => b.d[sc] else +b.d[sc]
      (if o.dir == \asc => 1 else -1) * (if a > b => 1 else if a < b => -1 else 0)
    @_data = d.map (d) -> d.d
    @fire \change, {row: 0, col: 0, data: @_data, range: true}
    @render-selection!
    @render!

  insert: ->
    {sc,ec,sr,er} = @_bound defined: false
    if !ec? => d = @_data.splice sr, 0, []
    if !er? => d = @_data.map -> it.splice sc, 0, ''
    @fire \change, {row: sr, col: sc, data: d, range: true}
    @les.end = @les.start
    @render-selection!
    @render!
    return

  slice: ->
    {sc,ec,sr,er} = @_bound defined: false
    if !ec? => d = @_data.splice sr, (er - sr + 1)
    if !er? => d = @_data.map -> it.splice sc, (ec - sc + 1)
    @fire \change, {row: sr, col: sc, data: d, range: true}
    @les.end = @les.start
    @render-selection!
    @render!
    return

if module? => module.exports = sheet
else if window? => window.sheet = sheet
