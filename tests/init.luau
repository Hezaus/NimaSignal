do -- Checks
  local filename: string = debug.info(1, "s")
  local version = "zune 0.5.2+0.700"

  -- ANSI color codes
  local RED = "\27[1;31m" -- bold red
  local BLUE = "\27[34m" -- filenames, versions
  local YELLOW = "\27[1;33m" -- bold yellow for commands
  local CYAN = "\27[1;36m" -- bold cyan for notes
  local GREEN = "\27[32m" -- links
  local RESET = "\27[0m"

  if _VERSION ~= version then
    print(([[
  %sNote:%s This file has been written on
    %s
  but is being run with
    %s
  ]]):format(CYAN, RESET, BLUE .. version .. RESET, RED .. _VERSION .. RESET))
  end

  if not zune then
    print(([[
  %sError:%s This test file must be run using Zune:
    %s%s%s
  Get Zune here:
    %shttps://github.com/Scythe-Technology/zune/releases%s
    ]]):format(RED, RESET, YELLOW, "zune test ", BLUE .. filename .. RESET, GREEN, RESET))
    return
  end

  if not zune.testing.running then
    print(([[
  %sError:%s This test file must be run using:
    %s%s%s
  ]]):format(RED, RESET, YELLOW, "zune test ", BLUE .. filename .. RESET))
    return
  end
end

local task = zune.task
local testing = zune.testing

local test, describe = testing.test, testing.describe
local expect = testing.expect

local NimaSignal = require("@NimaSignal")

describe("NimaSignal", function()
  ------------------------
  -- Creation
  ------------------------
  describe("new", function()
    test("creates a new signal instance", function()
      local signal = NimaSignal.new()

      expect(signal).toBeDefined()
      expect(getmetatable(signal)).toBe(NimaSignal)
    end)
  end)

  ------------------------
  -- Connect + Fire
  ------------------------
  describe("Connect", function()
    test("listener is called on Fire", function()
      local signal = NimaSignal.new()
      local called = false

      signal:Connect(function()
        called = true
      end)

      signal:Fire()

      expect(called).toBe(true)
    end)

    test("multiple listeners fire in order", function()
      local signal = NimaSignal.new()
      local output = {}

      signal:Connect(function()
        table.insert(output, 1)
      end)

      signal:Connect(function()
        table.insert(output, 2)
      end)

      signal:Fire()

      local expected_output = { 1, 2 }

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)

    test("disconnect during fire does not break iteration order", function()
      local signal = NimaSignal.new()
      local output = {}

      local disconnect
      disconnect = signal:Connect(function()
        table.insert(output, 1)
        disconnect()
      end)

      signal:Connect(function()
        table.insert(output, 2)
      end)

      signal:Fire()

      local expected_output = { 1, 2 }

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)
  end)

  ------------------------
  -- Once
  ------------------------
  describe("Once", function()
    test("fires only once", function()
      local signal = NimaSignal.new()
      local count = 0

      signal:Once(function()
        count += 1
      end)

      signal:Fire()
      signal:Fire()

      assert(count == 1)
    end)

    test("Once listener can disconnect itself safely", function()
      local signal = NimaSignal.new()
      local count = 0

      local disconnect
      disconnect = signal:Once(function()
        count += 1
        disconnect()
      end)

      signal:Fire()
      signal:Fire()

      expect(count).toBe(1)
    end)
  end)

  ------------------------
  -- DisconnectAll
  ------------------------
  describe("DisconnectAll", function()
    test("removes all listeners", function()
      local signal = NimaSignal.new()
      local called = 0

      signal:Connect(function()
        called += 1
      end)

      signal:Connect(function()
        called += 1
      end, true) -- sync

      signal:DisconnectAll()
      signal:Fire()

      expect(called).toBe(0)
    end)
  end)

  ------------------------
  -- Wait
  ------------------------
  describe("Wait", function()
    test("yields until Fire is called", function()
      local signal = NimaSignal.new()
      local value

      local thread = coroutine.create(function()
        value = signal:Wait()
      end)

      coroutine.resume(thread)
      signal:Fire(42)

      expect(value).toBe(42)
    end)
  end)

  ------------------------
  -- Destroy
  ------------------------
  describe("Destroy", function()
    test("clears all listeners and invalidates signal", function()
      local signal = NimaSignal.new()

      signal:Connect(function() end)
      signal:Destroy()

      expect(getmetatable(signal)).toBeNil()
      expect(next(signal)).toBeNil()
    end)
  end)

  ------------------------
  -- Edge cases
  ------------------------
  describe("Edge cases", function()
    test("Fire with no listeners does not error", function()
      local signal = NimaSignal.new()
      signal:Fire()
    end)

    test("nested Fire calls do not re-run active listeners", function()
      local signal = NimaSignal.new()
      local output = {}

      signal:Connect(function()
        table.insert(output, 1)
        signal:Fire() -- nested fire returns immediately
        table.insert(output, 3)
      end)

      signal:Connect(function()
        table.insert(output, 2)
      end)

      signal:Fire()

      local expected_output = { 1, 3, 2 }

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)

    test("listeners added during Fire run next Fire, not current", function()
      local signal = NimaSignal.new()
      local output = {}

      signal:Connect(function()
        table.insert(output, "outer")

        signal:Connect(function()
          table.insert(output, "inner")
        end)
      end)

      local expected_output = { "outer", "outer", "inner", "outer", "inner", "inner" }

      signal:Fire()

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end

      signal:Fire()

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end

      signal:Fire()

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)

    test("listener errors do not stop others", function()
      local signal = NimaSignal.new()
      local called = {}

      signal:Connect(function()
        table.insert(called, 1)
      end)

      signal:Connect(function()
        error("fail")
      end)

      signal:Connect(function()
        table.insert(called, 2)
      end)

      signal:Fire()

      local expected_called = { 1, 2 }

      for i, v in called do
        expect(v).toBe(expected_called[i])
      end
    end)

    ------------------------
    -- Sparse slot reuse
    ------------------------
    test("slots are reused correctly after disconnect", function()
      local signal = NimaSignal.new()
      local output = {}

      local d1 = signal:Connect(function()
        table.insert(output, 1)
      end)

      local _d2 = signal:Connect(function()
        table.insert(output, 2)
      end)

      d1() -- disconnect first listener

      signal:Connect(function()
        table.insert(output, 3)
      end) -- should reuse slot 1

      signal:Fire()

      -- Order is slot order: slot 1 (new listener 3), slot 2 (listener 2)
      local expected_output = { 3, 2 }

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)

    ------------------------
    -- Yield + sync combination
    ------------------------
    test("sync and yield listeners fire correctly", function()
      local signal = NimaSignal.new()
      local output = {}

      signal:Connect(function()
        table.insert(output, "sync")
      end, true)

      signal:Connect(function()
        task.wait()
        table.insert(output, "yield")
      end) -- yield

      signal:Fire()

      local expected_output = { "sync" }

      -- Sync runs immediately
      for i, v in output do
        expect(v).toBe(expected_output[i])
      end

      task.wait() -- simulate scheduler

      expected_output[2] = "yield"

      for i, v in output do
        expect(v).toBe(expected_output[i])
      end
    end)

    ------------------------
    -- Multiple Waits
    ------------------------
    test("multiple Waits resume correctly", function()
      local signal = NimaSignal.new()
      local results = {}

      local co1 = coroutine.create(function()
        local v1, v2 = signal:Wait()
        table.insert(results, { v1, v2 })
      end)

      local co2 = coroutine.create(function()
        local v1, v2 = signal:Wait()
        table.insert(results, { v1, v2 })
      end)

      coroutine.resume(co1)
      coroutine.resume(co2)

      signal:Fire(10, 20)
      task.wait()

      local expected_results = { 10, 20 }

      for _, result in results do
        for i, v in result do
          expect(v).toBe(expected_results[i])
        end
      end
    end)

    ------------------------
    -- Argument forwarding
    ------------------------
    test("listeners receive multiple arguments correctly", function()
      local signal = NimaSignal.new()
      local received = {}

      signal:Connect(function(a, b, c)
        table.insert(received, { a, b, c })
      end)

      signal:Fire(1, "hello", true)

      local expected_receive = { 1, "hello", true }

      for i, v in received[1] do
        expect(v).toBe(expected_receive[i])
      end
    end)

    ------------------------
    -- Mid-fire Reclaim
    ------------------------
    test("Reclaim during Fire sets RECLAIM_BIT and continues safely", function()
      local signal = NimaSignal.new()
      local called = {}

      signal:Connect(function()
        table.insert(called, 1)
        signal:Reclaim()
      end, true)

      signal:Connect(function()
        table.insert(called, 2)
      end, true)

      signal:Fire()

      local expected_call = { 1, 2, 1, 2 }

      for i, v in called do
        expect(v).toBe(expected_call[i])
      end

      -- Fire again should not crash
      signal:Fire()

      for i, v in called do
        expect(v).toBe(expected_call[i])
      end
    end)

    ------------------------
    -- Destroy during Fire
    ------------------------
    test("Destroy during Fire sets DESTROYED_BIT and continues safely", function()
      local signal = NimaSignal.new()
      local called = {}

      signal:Connect(function()
        table.insert(called, 1)
        signal:Destroy()
      end, true)

      signal:Connect(function()
        table.insert(called, 2)
      end, true)

      signal:Fire()

      local expected_call = { 1, 2 }

      for i, v in called do
        expect(v).toBe(expected_call[i])
      end

      -- Signal should now be invalid
      expect(getmetatable(signal)).toBeNil()
    end)
  end)
end)
