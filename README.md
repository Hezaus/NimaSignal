# NimaSignal

Functions like any other signal library for Luau.

---

## **Features**

* **Stable Dispatch Order (During `Fire`)**
  While a signal is firing, listener arrays are not mutated.
  Added/removed listeners do not affect the order of the current dispatch.
  (Order across **different** fires is not guaranteed, since free slots may later be reused.)

* **Deferred Mutations**
  Adding or removing listeners during a dispatch is deferred until the dispatch is finished.

* **Separate Sync and Yield Paths**
  Sync listeners run immediately.
  Yield listeners run using a coroutine pool.

* **Once Listeners**
  Once listeners are isolated into generations and cleaned safely.
  Nested dispatching cannot cause them to fire multiple times.

* **Wait Support**
  `Wait()` yields the current thread until the next `Fire`.

* **Nested Dispatch Safe**
  Recursive `Fire` calls correctly swap once-lists and wait-lists.

* **Slot Reuse and Reclaim**
  Free slots from disconnected listeners are reused automatically.
  `Reclaim()` rebuild the free slots for scenario like this `{ 1, 2, 3, nil, nil, nil, nil }` and is ignored during firing.

* **Mid-Dispatch Operations Safe**
  Disconnecting, destroying, reclaiming, or clearing listeners during a `Fire` cannot corrupt state.

* **Safe Destroy**
  Destroying mid-dispatch defers cleanup until after the dispatch completes.

---

## **Installation**

```bash
git clone https://github.com/Hezaus/NimaSignal
```

Or add `NimaSignal.lua` to your project and require it:

```lua
local NimaSignal = require(path.to.NimaSignal)
```

---

## **Usage**

### Creating a Signal

```lua
local signal = NimaSignal.new()
```

---

### Connecting Listeners

```lua
-- Sync listener
signal:Connect(function(a, b)
    print("Sync:", a, b)
end, true)

-- Yield listener (runs in coroutine)
signal:Connect(function(a, b)
    print("Yield:", a, b)
end)
```

---

### Fire the Signal

```lua
signal:Fire(1, "hello")
-- Sync listeners run immediately
-- Yield listeners run in coroutines
```

---

### Once Listeners

```lua
signal:Once(function()
    print("This will run only once")
end)

signal:Fire()
signal:Fire() -- listener will not run again
```

---

### Wait for Fire

```lua
coroutine.wrap(function()
    local a, b = signal:Wait()
    print("Wait received:", a, b)
end)()

signal:Fire(10, 20)
```

---

### Disconnecting Listeners

```lua
local disconnect = signal:Connect(function() end)
disconnect() -- Removes listener
```

---

### Disconnect All

```lua
signal:DisconnectAll({ sync = true, yield = true, once_sync = true, once_yield = true })

-- OR

signal:DisconnectAll()
```

---

### Destroying a Signal

```lua
signal:Destroy()
-- Clears all listeners and invalidates signal
```

---

## **Behavior Guarantees**

1. **Listener iteration order** is preserved during `Fire`.
2. **Listeners added during Fire** do **not run in the current Fire**, but will run in the next Fire.
3. **Nested Fires** are safe: Fire calls during a Fire do not re-run currently active listeners.
4. **Errors in listeners** do not stop other listeners.
5. **Reclaim** and **Destroy** can be safely called mid-Fire.
6. **Free slots** are reused efficiently, preventing memory leaks.

---

## **Example: Dynamic Listener Growth**

```lua
local signal = NimaSignal.new()

signal:Connect(function()
    print("Outer listener")

    signal:Connect(function()
      print("Inner listener")
    end, true)
end, true)

-- Fire #1
signal:Fire()
-- Output: Outer listener

-- Fire #2
signal:Fire()
-- Output:
-- Outer listener
-- Inner listener

-- Fire #3
signal:Fire()
-- Output:
-- Outer listener
-- Inner listener (first added)
-- Inner listener (second added)
```

---

## **Testing**

Run all tests using Zune:

```bash
zune test tests
```

The tests cover:

* Connect, Once, Fire, Wait
* Disconnect / DisconnectAll
* Destroy & Reclaim
* Nested Fire and mid-fire listener modifications
* Argument forwarding and edge cases

---

## **License**

MIT License - free to use, modify, and distribute.
