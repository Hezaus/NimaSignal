--!optimize 2
--!strict

------------------------
-- Bit flag constants
------------------------
local IS_FIRING_BIT = 2 ^ 0
local DESTROYED_BIT = 2 ^ 1
local DISCONNECT_ALL_SYNC_BIT = 2 ^ 2
local DISCONNECT_ALL_YIELD_BIT = 2 ^ 3
local DISCONNECT_ALL_ONCE_SYNC_BIT = 2 ^ 4
local DISCONNECT_ALL_ONCE_YIELD_BIT = 2 ^ 5
local RECLAIM_BIT = 2 ^ 6
local ONCE_BIT = 2 ^ 7

local DISCONNECT_BITS = {
  sync = DISCONNECT_ALL_SYNC_BIT,
  yield = DISCONNECT_ALL_YIELD_BIT,
  once_sync = DISCONNECT_ALL_ONCE_SYNC_BIT,
  once_yield = DISCONNECT_ALL_ONCE_YIELD_BIT,
}

------------------------
-- Bit helpers
------------------------
local function has_bit(state: number, flag: number): boolean
  return state // flag % 2 == 1
end

local function set_bit(state: number, flag: number): number
  return state + flag
end

------------------------
-- Once-generation helpers
------------------------
local function get_once_gen(state: number): number
  return state // ONCE_BIT
end

------------------------
-- Error handling
------------------------
local warn: <T...>(T...) -> () = warn or print

local function error_handler(message: string): ()
  warn(debug.traceback(message))
end

------------------------
-- Coroutine/thread helpers
------------------------
local idle_threads: { thread } = {}
local idle_count: number = 0

local function resume_handler<A...>(fn: (A...) -> (), ...: A...): ()
  xpcall(fn, error_handler, ...)

  idle_count += 1
  idle_threads[idle_count] = coroutine.running()
end

local function thread_loop(handler: <A...>(A...) -> ()): ()
  while true do
    handler(coroutine.yield())
  end
end

local function get_thread(): thread
  if idle_count == 0 then
    local thread = coroutine.create(thread_loop)
    coroutine.resume(thread, resume_handler)

    return thread
  end

  local thread = idle_threads[idle_count]
  idle_threads[idle_count] = nil
  idle_count -= 1

  return thread
end

------------------------
-- Module Helper
------------------------
local function reset_group(self: { [any]: { [any]: any, [""]: nil } | any }, a, b, c, d): ()
  local A, B, C, D = self[a], self[b], self[c], self[d]
  self[a], self[b], self[c], self[d] = {}, {}, {}, {}

  table.clear(A)
  table.clear(B)
  table.clear(C)
  table.clear(D)

  A[""], B[""], C[""], D[""] = nil, nil, nil, nil
end

local function reset_once(self: { [any]: { [any]: any, [""]: nil } | any }, field): ()
  local t = self[field]
  self[field] = {}

  table.clear(t)
  t[""] = nil
end

------------------------
-- Module
------------------------

--[=[
@class NimaSignal

A signal implementation for Luau.
]=]
local NimaSignal = {}
NimaSignal.__index = NimaSignal

------------------------
-- Module types
------------------------
export type self<
  f = (...unknown) -> (),
  tf = { [number]: f?, [""]: nil },
  tn = { [number]: number, [""]: nil },
  th = { thread }
> = setmetatable<{
  sync: tf,
  free_sync: tn,
  to_add_sync: tf,
  to_remove_sync: tn,

  yield: tf,
  free_yield: tn,
  to_add_yield: tf,
  to_remove_yield: tn,

  once_sync: tf,
  next_once_sync: tf,
  once_yield: tf,
  next_once_yield: tf,

  wait_threads: th,
  next_wait_threads: th,

  _state: number,
}, typeof(NimaSignal)>

type function signal_dispatch(s: type, f: type)
  assert(s:is("table"))
  assert(f:is("function"))

  local parameters = f:parameters()

  local signal = types.newtable()
  signal:setreadproperty(types.singleton("Wait"), types.newfunction({ head = { s } }, parameters))

  local head = parameters.head or {}
  parameters.head = head

  table.insert(head, 1, s)
  signal:setreadproperty(types.singleton("Fire"), types.newfunction(parameters))

  return signal
end

type signal_instance<f = (...unknown) -> ()> = {
  --[=[
    @within NimaSignal
    @param listener (a...) -> () -- Listener callback
    @param is_sync boolean? -- If true, listener runs during Fire on the current thread
    @return () -> () -- disconnect function
    Connects a listener to the signal.
  ]=]
  read Connect: (self: signal_instance<f>, listener: f, is_sync: boolean?) -> () -> (),

  --[=[
  @within NimaSignal
  @param listener (...any) -> () -- Listener callback
  @param is_sync boolean? -- If true, runs on current thread when fired
  @return () -> () -- disconnect function
]=]
  read Once: (self: signal_instance<f>, listener: f, is_sync: boolean?) -> () -> (),

  --[=[
    @within NimaSignal
    Rebuilds free-slot lists for sync and yield listener arrays to compact sparse holes.
    Ignored while a dispatch is in progress.
  ]=]
  read Reclaim: (self: signal_instance<f>) -> (),

  --[=[
  @within NimaSignal
  @param to_disconnect { sync?: boolean, yield?: boolean, once_sync?: boolean, once_yield?: boolean }?
  Clears listener groups specified by `to_disconnect`.

  If called during dispatch, the request is queued and applied after the dispatch completes.

  If `to_disconnect` is nil, all listener groups are cleared.
]=]
  read DisconnectAll: (
    self: signal_instance<f>,
    to_disconnect: { sync: boolean?, yield: boolean?, once_sync: boolean?, once_yield: boolean? }?
  ) -> (),

  --[=[
    @within NimaSignal
    Removes all listeners and clears internal tables.

    If called during dispatch, cleanup is deferred until the dispatch finishes. After destruction the signal table is cleared and its metatable removed.
  ]=]
  read Destroy: (self: signal_instance<f>) -> (),
}
export type Signal<f = (...unknown) -> ()> = signal_instance<f> & signal_dispatch<signal_instance<f>, f>

------------------------
-- Module functions
------------------------

--[=[
  @within NimaSignal
  @return self & Signal
  Creates a new signal instance.
]=]
function NimaSignal.new()
  return setmetatable({
    sync = {},
    free_sync = {},
    to_add_sync = {},
    to_remove_sync = {},

    yield = {},
    free_yield = {},
    to_add_yield = {},
    to_remove_yield = {},

    once_sync = {},
    next_once_sync = {},

    once_yield = {},
    next_once_yield = {},

    wait_threads = {},
    next_wait_threads = {},

    _state = 0, -- Use for bitpacking
  }, NimaSignal) :: self & Signal
end

--[=[
  @within NimaSignal
  @param listener (a...) -> () -- Listener callback
  @param is_sync boolean? -- If true, listener runs during Fire on the current thread
  @return () -> () -- disconnect function
  Connects a listener to the signal.
]=]
function NimaSignal.Connect<a...>(
  self: self<(a...) -> ()> | Signal<(a...) -> ()>,
  listener: (a...) -> (),
  is_sync: boolean?
): () -> ()
  type fn = (a...) -> ()
  type internal = self<fn>

  local slots: { fn? }, free_slots: { number }, to_remove: { number }

  if is_sync then
    slots, free_slots, to_remove =
      (self :: internal).sync, (self :: internal).free_sync, (self :: internal).to_remove_sync
  else
    slots, free_slots, to_remove =
      (self :: internal).yield, (self :: internal).free_yield, (self :: internal).to_remove_yield
  end

  local slot: number

  if has_bit((self :: internal)._state, IS_FIRING_BIT) then
    local to_add: { fn? } = not is_sync and (self :: internal).to_add_yield or (self :: internal).to_add_sync
    local next_add = #to_add + 1

    to_add[next_add] = listener
    slot = free_slots[next_add] or (#slots + next_add - #free_slots)
  else
    slot = table.remove(free_slots) or #slots + 1
    slots[slot] = listener
  end

  local disconnected = false
  return function(): ()
    if disconnected then return end
    disconnected = true

    if has_bit((self :: internal)._state, IS_FIRING_BIT) then
      table.insert(to_remove :: { any }, slot)
    else
      slots[slot] = nil
      table.insert(free_slots :: { number }, slot)
    end
  end
end

--[=[
  @within NimaSignal
  @param listener (...any) -> () -- Listener callback
  @param is_sync boolean? -- If true, runs on current thread when fired
  @return () -> () -- disconnect function
]=]
function NimaSignal.Once<a...>(
  self: self<(a...) -> ()> | Signal<(a...) -> ()>,
  listener: (a...) -> (),
  is_sync: boolean?
): () -> ()
  type fn = (a...) -> ()
  type internal = self<fn>

  local slots: { fn? } = is_sync and (self :: internal).once_sync or (self :: internal).once_yield
  local generation = get_once_gen((self :: internal)._state)

  local slot = #slots + 1
  slots[slot] = listener

  return function()
    if generation < get_once_gen((self :: internal)._state) then return end
    slots[slot] = nil
  end
end

--[=[
  @within NimaSignal
  @return ...any -- values passed to Fire
]=]
function NimaSignal.Wait<a...>(self: self<(a...) -> ()> | Signal<(a...) -> ()>): a...
  table.insert((self :: self).wait_threads, coroutine.running())
  return coroutine.yield()
end

--[=[
  @within NimaSignal
  @param ...any
  Dispatches all current listeners:
    1. sync listeners
    2. once-sync listeners
    3. yield listeners
    4. once-yield listeners
    5. resumes waiting coroutines

  Behavior notes:
  - Listener lists are not mutated during dispatch; connect/disconnects are queued.
  - Destroy() or DisconnectAll() requests made during dispatch are applied
  after the dispatch completes.
]=]
function NimaSignal.Fire<a...>(self: self<(a...) -> ()> | Signal<(a...) -> ()>, ...: a...): ()
  if (self :: self)._state % 2 == 1 then return end

  local sync, free_sync, to_add_sync, to_remove_sync =
    (self :: self).sync, (self :: self).free_sync, (self :: self).to_add_sync, (self :: self).to_remove_sync
  local yield, free_yield, to_add_yield, to_remove_yield =
    (self :: self).yield, (self :: self).free_yield, (self :: self).to_add_yield, (self :: self).to_remove_yield

  local once_sync, next_once_sync = (self :: self).once_sync, (self :: self).next_once_sync
  local once_yield, next_once_yield = (self :: self).once_yield, (self :: self).next_once_yield
  local wait_threads, next_wait_threads = (self :: self).wait_threads, (self :: self).next_wait_threads;

  (self :: self).once_sync, (self :: self).next_once_sync = next_once_sync, once_sync;
  (self :: self).once_yield, (self :: self).next_once_yield = next_once_yield, once_yield;
  (self :: self).wait_threads, (self :: self).next_wait_threads = next_wait_threads, wait_threads;

  (self :: self)._state += ONCE_BIT + IS_FIRING_BIT

  type fn = (a...) -> ()

  for _, listener in sync :: { fn } do
    xpcall(listener, error_handler, ...)
  end

  for _, listener in once_sync :: { fn } do
    xpcall(listener, error_handler, ...)
  end

  for _, listener in yield do
    coroutine.resume(get_thread(), listener, ...)
  end

  for _, listener in once_yield do
    coroutine.resume(get_thread(), listener, ...)
  end

  for _, thread in wait_threads do
    coroutine.resume(thread, ...)
  end

  local state = (self :: self)._state

  if state % (DESTROYED_BIT * 2) >= DESTROYED_BIT then
    setmetatable(self, nil)

    for _, value in self do
      if type(value) == "table" then table.clear(value) end
    end

    table.clear(self :: any)
    return
  end

  table.clear(once_sync)
  table.clear(once_yield)
  table.clear(wait_threads)

  if state % (DISCONNECT_ALL_SYNC_BIT * 2) < DISCONNECT_ALL_SYNC_BIT then
    local slots_count = #sync
    local free_slots_count = #free_sync

    for _, listener in to_add_sync do
      sync[free_slots_count > 0 and free_sync[free_slots_count] or slots_count + 1] = listener

      if free_slots_count > 0 then
        free_sync[free_slots_count] = nil
        free_slots_count -= 1
      end
    end

    for _, index_to_remove in to_remove_sync do
      sync[index_to_remove] = nil

      free_slots_count += 1
      free_sync[free_slots_count] = index_to_remove
    end

    table.clear(to_add_sync)
    table.clear(to_remove_sync)
  else
    (self :: self).sync, (self :: self).free_sync, (self :: self).to_add_sync, (self :: self).to_remove_sync =
      {}, {}, {}, {}

    table.clear(sync)
    table.clear(free_sync)
    table.clear(to_add_sync)
    table.clear(to_remove_sync)

    sync[""], free_sync[""], to_add_sync[""], to_remove_sync[""] = nil, nil, nil, nil
    state -= DISCONNECT_ALL_SYNC_BIT
  end

  if state % (DISCONNECT_ALL_YIELD_BIT * 2) < DISCONNECT_ALL_YIELD_BIT then
    local slots_count = #yield
    local free_slots_count = #free_yield

    for _, listener in to_add_yield do
      yield[free_slots_count > 0 and free_yield[free_slots_count] or slots_count + 1] = listener

      if free_slots_count > 0 then
        free_yield[free_slots_count] = nil
        free_slots_count -= 1
      end
    end

    for _, index_to_remove in to_remove_yield do
      yield[index_to_remove] = nil

      free_slots_count += 1
      free_yield[free_slots_count] = index_to_remove
    end

    table.clear(to_add_yield)
    table.clear(to_remove_yield)
  else
    (self :: self).yield, (self :: self).free_yield, (self :: self).to_add_yield, (self :: self).to_remove_yield =
      {}, {}, {}, {}

    table.clear(yield)
    table.clear(free_yield)
    table.clear(to_add_yield)
    table.clear(to_remove_yield)

    yield[""], free_yield[""], to_add_yield[""], to_remove_yield[""] = nil, nil, nil, nil
    state -= DISCONNECT_ALL_YIELD_BIT
  end

  if state % (DISCONNECT_ALL_ONCE_SYNC_BIT * 2) >= DISCONNECT_ALL_ONCE_SYNC_BIT then
    (self :: self).once_sync = {}

    table.clear(once_sync)
    once_sync[""] = nil

    state -= DISCONNECT_ALL_ONCE_SYNC_BIT
  end

  if state % (DISCONNECT_ALL_ONCE_YIELD_BIT * 2) >= DISCONNECT_ALL_ONCE_YIELD_BIT then
    (self :: self).once_yield = {}

    table.clear(once_yield)
    once_yield[""] = nil

    state -= DISCONNECT_ALL_ONCE_YIELD_BIT
  end

  if state % (RECLAIM_BIT * 2) >= RECLAIM_BIT then
    local next_free_sync_slot, next_free_yield_slot = 1, 1
    local last_sync_index, last_yield_index = 0, 0

    table.clear(free_sync)
    table.clear(free_yield)

    for index in sync do
      if index ~= last_sync_index + 1 then
        for j = last_sync_index + 1, index - 1 do
          free_sync[next_free_sync_slot] = j
          next_free_sync_slot += 1
        end
      end

      last_sync_index = index
    end

    for index in yield do
      if index ~= last_yield_index + 1 then
        for j = last_yield_index + 1, index - 1 do
          free_yield[next_free_yield_slot] = j
          next_free_yield_slot += 1
        end
      end

      last_yield_index = index
    end

    state -= RECLAIM_BIT
  end

  (self :: self)._state = state - IS_FIRING_BIT
end

--[=[
  @within NimaSignal
  Rebuilds free-slot lists for sync and yield listener arrays to compact sparse holes.
  Ignored while a dispatch is in progress.
]=]
function NimaSignal.Reclaim<a...>(self: self<(a...) -> ()> | Signal<(a...) -> ()>): ()
  if has_bit((self :: self)._state, IS_FIRING_BIT) then
    if has_bit((self :: self)._state, RECLAIM_BIT) then return end
    (self :: self)._state = set_bit((self :: self)._state, RECLAIM_BIT)
    return
  end

  local sync, free_sync = (self :: self).sync, (self :: self).free_sync
  local yield, free_yield = (self :: self).yield, (self :: self).free_yield
  local next_free_sync_slot, next_free_yield_slot = 1, 1
  local last_sync_index, last_yield_index = 0, 0

  table.clear(free_sync)
  table.clear(free_yield)

  for index in sync do
    if index ~= last_sync_index + 1 then
      for j = last_sync_index + 1, index - 1 do
        free_sync[next_free_sync_slot] = j
        next_free_sync_slot += 1
      end
    end

    last_sync_index = index
  end

  for index in yield do
    if index ~= last_yield_index + 1 then
      for j = last_yield_index + 1, index - 1 do
        free_yield[next_free_yield_slot] = j
        next_free_yield_slot += 1
      end
    end

    last_yield_index = index
  end
end

--[=[
  @within NimaSignal
  @param to_disconnect { sync?: boolean, yield?: boolean, once_sync?: boolean, once_yield?: boolean }?
  Clears listener groups specified by `to_disconnect`.

  If called during dispatch, the request is queued and applied after the dispatch completes.

  If `to_disconnect` is nil, all listener groups are cleared.
]=]
function NimaSignal.DisconnectAll<a...>(
  self: self<(a...) -> ()> | Signal<(a...) -> ()>,
  to_disconnect: { sync: boolean?, yield: boolean?, once_sync: boolean?, once_yield: boolean? }?
): ()
  to_disconnect = to_disconnect or DISCONNECT_BITS :: { [string]: boolean? }
  local state = (self :: self)._state

  if has_bit(state, IS_FIRING_BIT) then
    for key, boolean in to_disconnect do
      local flag = DISCONNECT_BITS[key]
      if not has_bit(state, flag) and boolean then state = set_bit(state, flag) end
    end

    (self :: self)._state = state
    return
  end

  type t_any = { [any]: any }

  if to_disconnect.sync then reset_group(self :: t_any, "sync", "free_sync", "to_add_sync", "to_remove_sync") end
  if to_disconnect.yield then reset_group(self :: t_any, "yield", "free_yield", "to_add_yield", "to_remove_yield") end
  if to_disconnect.once_sync then reset_once(self :: t_any, "once_sync") end
  if to_disconnect.once_yield then reset_once(self :: t_any, "once_yield") end
end

--[=[
  @within NimaSignal
  Removes all listeners and clears internal tables.

  If called during dispatch, cleanup is deferred until the dispatch finishes. After destruction the signal table is cleared and its metatable removed.
]=]
function NimaSignal.Destroy<a...>(self: self<(a...) -> ()> | Signal<(a...) -> ()>): ()
  local state = (self :: self)._state

  if not has_bit(state, IS_FIRING_BIT) then
    setmetatable(self, nil)

    for _, value in self do
      if type(value) == "table" then table.clear(value) end
    end

    table.clear(self :: any)
  elseif not has_bit(state, DESTROYED_BIT) then
    (self :: self)._state = set_bit(state, DESTROYED_BIT)
  end
end

return table.freeze(NimaSignal)
