-- SPDX-License-Identifier: GPL-3.0-or-later

-- The proof that a partner belongs to a saved pair (lib/coop/pairproof.lua) and the hash it uses (lib/sha256.lua).
-- The worlds are two or three real clients on the fake relay, each with a disk of its own that outlives its app.
local F = require("test.fake")
local json = require("lib.json")
local Coop = require("lib.coop")
local checkpoint = require("lib.checkpoint")
local sha = require("lib.sha256")
local A = require("data.symbols").addr
local T = {}

-- FIPS 180-4's examples, the empty text, and every length around a block's edge against known digests
function T.sha256_gives_the_published_digests()
  assert(sha.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  assert(sha.hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  assert(sha.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
    == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
  assert(sha.hex(("a"):rep(1000)) == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
end

-- RFC 4231, cases 1, 2 and 6 (a key longer than a block)
function T.hmac_gives_the_published_digests()
  assert(sha.hmac(("\x0b"):rep(20), "Hi There") == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
  assert(sha.hmac("Jefe", "what do ya want for nothing?") == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
  assert(sha.hmac(("\xaa"):rep(131), "Test Using Larger Than Block-Size Key - Hash Key First")
    == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
end

-- ---- the worlds ----------------------------------------------------------------------------------------------------------

local NONE = { poll = function() end }
local INDEX = "cp/index.json"
local VAR = 0x20 -- a var index of the fake game, only read back

local function memfs(from)
  local files = {}
  for k, v in pairs(from and from.files or {}) do files[k] = v end
  return { files = files,
    read = function(p) local v = files[p]; return type(v) == "string" and v or nil end,
    write = function(p, d) files[p] = d; return true end,
    remove = function(p) files[p] = nil end,
    rename = function(a, b) if files[a] == nil then return false end files[b], files[a] = files[a], nil; return true end,
    exists = function(p) return files[p] ~= nil end }
end

-- A state is a copy of the RAM, as in checkpoint_test.lua
local function with_states(env, fs)
  env.fs = fs
  env.state_save = function(path)
    local snap = {}
    for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
    fs.files[path] = snap
    return true
  end
  env.state_load = function(path)
    local snap = fs.files[path]
    if type(snap) ~= "table" then return false end
    for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
    for a, v in pairs(snap) do env.mem.bytes[a] = v end
    return true
  end
end

-- An alpha 3 app: it says and knows nothing of proofs, takes what the host names, and its build is another one
local function older(c)
  c.build_key = "0.0.0.0"
  function c:_pp_refuses() return false end
  function c:_pp_proved() return true end
  function c:_pp_hello(msg, _, _, go) go(msg) end
  function c:_pp_tell() return self.cp:announce() end
  function c:_pp_on_msg() end
end

-- A world of n players. w.app(k, disk, opts): player k's app opened with that disk; w.meet(): the first hosts and the others come in
local function world(n)
  local w = { relay = n == 3 and F.trio_relay() or F.relay(), n = n, c = {}, env = {}, sent = {} }
  local handle = w.relay.handle
  if handle then
    function w.relay.handle(s, msg)
      if msg.t ~= "create" and msg.t ~= "join" then
        w.sent[#w.sent + 1] = msg
        if w.lose and w.lose(msg) then return end
        if w.forge then w.forge(msg) end
      end
      return handle(s, msg)
    end
  end
  function w.app(k, disk, opts)
    if w.c[k] and w.c[k].sock then w.relay.drop(w.c[k].sock); w.c[k].sock = nil end
    local env = F.rom_env()
    F.game_boot(env, 0, 9, 8 + 2 * k, 10, 1, k % 2)
    env.socket, env.tr_auto = w.relay.socket, true
    env.mem.write8(A.sGlobalScriptContextStatus, 2)
    F.set_var(env, Coop.SAVE_VAR, opts and opts.n or 0)
    with_states(env, disk)
    env.said = {}
    local log = env.log
    env.log = function(...) env.said[#env.said + 1] = table.concat({ ... }, " "); if log then return log(...) end end
    w.env[k], w.c[k] = env, Coop.new(env)
    if opts and opts.older then older(w.c[k]) end
    w.c[k]:checkpoints("cp/", { fs = disk, known = opts and opts.known, same = opts and opts.same, pair = opts and opts.pair,
      rand = "seed of player " .. k .. " " .. tostring(env) })
    return w.c[k]
  end
  function w.frames(count)
    for _ = 1, count do
      for k = 1, n do w.relay.pump(w.c[k] and w.c[k].sock or NONE) end
      for k = 1, n do if w.c[k] then w.c[k]:on_frame(); F.stub_frame(w.env[k]) end end
    end
  end
  function w.enter(k)
    if n == 2 then assert(w.c[k]:join(w.room, "127.0.0.1"))
    else
      local c = w.c[k]
      assert(c:connect("127.0.0.1"))
      c.joining = { addr = "127.0.0.1", room = w.room }
      c:install()
      c:send({ t = "join", room = w.room, seat = k - 1 })
    end
    w.frames(5)
  end
  function w.meet(only)
    assert(w.c[1]:host("127.0.0.1", nil, n == 3 and 3 or nil))
    w.frames(1)
    w.room = w.c[1].room
    for k = 2, only or n do w.enter(k) end
    w.frames(5)
  end
  return w
end

local function index(disk) return json.decode(disk.files[INDEX]) end
local function entry(disk, p) local i = index(disk); return i.pairs[p] end
local function ids(e)
  local out = {}
  for _, a in ipairs(e and e.auto or {}) do out[#out + 1] = a.id end
  return table.concat(out, " ")
end

-- Two (or three) players that played together: their disks and their pair, with a first checkpoint in all
local function friends(n)
  local disks = {}
  local w = world(n)
  for k = 1, n do disks[k] = memfs(); w.app(k, disks[k]) end
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local p = w.c[1].cp_pair
  for k = 1, n do assert(w.c[k].cp_pair == p and p, "one pair") end
  for k = 1, n do assert(#(entry(disks[k], p) or { auto = {} }).auto > 0, "a checkpoint of all in " .. k) end
  return disks, p, w
end

-- The same as an app of before the secrets left it
local function before_secrets(disk)
  local i = index(disk)
  for _, d in pairs(i.pairs) do d.keys, d.nkeys, d.kt = nil, nil, nil end
  disk.files[INDEX] = json.encode(i)
end

-- What disk holds of pair p, to compare later
local function print_of(disk, p)
  local out = {}
  for f, v in pairs(disk.files) do if f:find(p, 1, true) then out[#out + 1] = f .. "=" .. tostring(v) end end
  table.sort(out)
  local e = entry(disk, p) or {}
  local rest = {}
  for _, k in ipairs({ "seq", "top", "back" }) do rest[#rest + 1] = k .. ":" .. tostring(e[k]) end
  return table.concat(out, "\n") .. "\n" .. ids(e) .. table.concat(rest, " ") .. table.concat(e.keys or {}, " ") .. json.encode(e.slots or {})
end

-- No secret of any disk in what was sent (but the one "kk" that gives it) or in a log
local function no_leak(w, disks)
  local keys = {}
  for _, disk in ipairs(disks) do
    for _, d in pairs(index(disk).pairs) do
      for _, l in ipairs({ d.keys or {}, d.nkeys or {} }) do for _, k in ipairs(l) do keys[k] = true end end
    end
  end
  local given = {}
  for _, msg in ipairs(w.sent) do
    local text = json.encode(msg)
    for k in pairs(keys) do
      if text:find(k, 1, true) then
        assert(msg.t == "kk", "a secret in a " .. msg.t)
        given[k] = (given[k] or 0) + 1
      end
    end
  end
  for _, env in pairs(w.env) do
    for _, line in ipairs(env.said) do for k in pairs(keys) do assert(not line:find(k, 1, true), "a secret in the log: " .. line) end end
  end
  return given
end

-- What a stranger who read pair p's id has: files with the names the friend's saves have (they are numbers), and no secret, or one it made up
local function stranger(p, key)
  local disk, auto = memfs(), {}
  for i = 3, 1, -1 do
    auto[#auto + 1] = { id = p .. "-" .. i, t = os.time() + 100, zone = 1, n = i }
    disk.files["cp/" .. p .. "-" .. i .. ".ss"] = {}
  end
  disk.files[INDEX] = json.encode({ v = 1, pairs = { [p] = { seq = 3, auto = auto, slots = {}, keys = key and { key } or nil } } })
  return disk
end

-- ---- two players ---------------------------------------------------------------------------------------------------------

function T.a_first_meeting_gives_both_the_same_secret_once()
  local disks, p, w = friends(2)
  local a, b = entry(disks[1], p), entry(disks[2], p)
  assert(a.keys and b.keys and #a.keys == 1 and a.keys[1] == b.keys[1] and checkpoint.valid_key(a.keys[1]), "the same secret in both")
  assert(a.nkeys == nil, "and the host heard that it is there")
  assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil, "nobody was asked")
  assert(no_leak(w, disks)[a.keys[1]] == 1, "it went once")
end

function T.the_pair_comes_back_by_its_proof_and_the_secret_is_not_sent_again()
  local disks, p = friends(2)
  local key = entry(disks[1], p).keys[1]
  for _, swap in ipairs({ false, true }) do -- then the other one hosts
    local w = world(2)
    w.app(1, disks[swap and 2 or 1]); w.app(2, disks[swap and 1 or 2])
    w.meet()
    w.frames(60)
    assert(w.c[1].cp_pair == p and w.c[2].cp_pair == p, "the same pair")
    assert(w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "shown by both")
    assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil, "nobody was asked")
    assert(next(no_leak(w, disks)) == nil, "the secret stays home")
    assert(w.c[1]:saves_view().together and w.c[2]:saves_view().together)
    assert(#entry(disks[1], p).keys == 1 and entry(disks[1], p).keys[1] == key)
  end
end

function T.a_cut_link_is_shown_again_with_other_numbers()
  local disks, p, w = friends(2)
  local first
  for _, m in ipairs(w.sent) do if m.t == "kv" then first = m end end
  w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
  w.sent = {}
  w.frames(1200)
  assert(w.c[1]:_pp_proved() and w.c[2]:_pp_proved() and w.c[2].cp_pair == p, "back, and shown")
  local again
  for _, m in ipairs(w.sent) do if m.t == "kv" and m.h then again = m end end
  assert(again, "a proof on this link too")
  assert(not first or json.encode(first) ~= json.encode(again), "and not the one of before")
  assert(next(no_leak(w, disks)) == nil)
end

-- The host's app closed and the relay made the guest the host: the pair goes on when the other comes back as its guest, and a stranger
-- that comes in its place gets nothing of it
function T.a_promoted_guest_knows_the_one_that_comes_back()
  local disks, p, w = friends(2)
  w.relay.drop(w.c[1].sock); w.c[1].sock = nil
  w.c[1]:disconnect("closed", "test")
  w.c[2].sock.seat = 0
  w.c[2]:_handle({ t = "promoted" })
  local two = w.c[2]
  w.c[1], w.sent = nil, {}
  w.frames(30)
  assert(two.is_host and two.cp_pair == p, "alone it is still of its pair")
  w.app(1, disks[1]); w.enter(1); w.frames(90)
  assert(not w.c[1].is_host and w.c[1].cp_pair == p and two.cp_pair == p and w.c[1]:_pp_proved() and two:_pp_proved(), "the same pair, shown by both")
  assert(two:_pp_who() == nil and w.c[1]:_pp_who() == nil and next(no_leak(w, disks)) == nil, "nobody asked, nothing sent")
  local was = print_of(disks[2], p)
  w.app(1, stranger(p, ("ab"):rep(32))); w.enter(1); w.frames(30)
  assert(w.c[1]:cp_who(true)); w.frames(Coop.CP_RETRY + 60)
  assert(two:saves_view().who.risk and two.cp_pair == nil and print_of(disks[2], p) == was, "its player is asked, and told that it showed nothing")
  assert(two:cp_who(false)); w.frames(Coop.CP_RETRY + 60)
  assert(two.cp_pair ~= p and two:saves_view().nw and print_of(disks[2], p) == was, "a stranger in that seat is somebody else")
end

function T.a_stranger_that_names_the_pair_as_a_guest_gets_one_of_its_own()
  for _, key in ipairs({ false, ("ab"):rep(32) }) do
    local disks, p = friends(2)
    local was = print_of(disks[1], p)
    local w = world(2)
    w.app(1, disks[1], { known = { [p] = "Ana" } }); w.app(2, stranger(p, key or nil))
    w.meet()
    w.frames(30)
    if w.c[2]:_pp_who() then w.c[2]:cp_who(true) end -- its own player says yes, of course
    w.frames(Coop.CP_RETRY + 60)
    local q = w.c[1]:saves_view().who
    assert(q and q.p == p and q.name == "Ana" and q.risk, "the friend's player is asked, and told that it could not show the secret")
    assert(print_of(disks[1], p) == was and w.c[1].cp_pair == nil and not w.c[2]:saves_view().together, "nothing is given meanwhile")
    assert(w.c[1]:cp_who(false))
    w.frames(Coop.CP_RETRY + 60)
    assert(print_of(disks[1], p) == was, "the friend's saves, their list and the secret as they were")
    assert(w.c[1].cp_pair and w.c[1].cp_pair ~= p and w.c[2].cp_pair == w.c[1].cp_pair, "a new partner, with a pair of its own")
    assert(w.c[1]:saves_view().nw and w.c[2]:saves_view().nw, "both portals are told that it is another one")
    assert(w.c[1]:saves_view().p == w.c[1].cp_pair and w.c[2]:saves_view().p == w.c[1].cp_pair, "and which pair they play as now")
    assert(#entry(disks[1], w.c[1].cp_pair).auto > 0, "and joint saves of their own")
    -- it comes again and again: one No is enough while the app runs, and it is the pair they made then
    local new = w.c[1].cp_pair
    for _ = 1, 2 do
      w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
      w.frames(1200)
      if w.c[2]:_pp_who() then w.c[2]:cp_who(true); w.frames(30) end
      assert(w.c[1]:_pp_who() == nil and w.c[1].cp_pair == new and w.c[2].cp_pair == new, "not asked again, and no pair more")
    end
    assert(print_of(disks[1], p) == was)
    -- the friend comes back
    w = world(2)
    w.app(1, disks[1]); w.app(2, disks[2])
    w.meet()
    w.frames(60)
    assert(w.c[1].cp_pair == p and w.c[2].cp_pair == p and w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "the friend is still the friend")
  end
end

function T.a_stranger_that_names_the_pair_as_the_host_is_given_nothing()
  local disks, p = friends(2)
  local was = print_of(disks[2], p)
  local w = world(2)
  w.app(1, stranger(p)); w.app(2, disks[2], { known = { [p] = "Ana" } })
  w.meet()
  w.frames(30)
  local q = w.c[2]:saves_view().who
  assert(q and q.risk and q.name == "Ana" and w.c[2].cp_pair ~= p, "this device has the secret and the host did not show it: its player is told so")
  assert(print_of(disks[2], p) == was)
  w.c[2]:cp_who(false)
  w.frames(Coop.CP_RETRY + 60)
  assert(print_of(disks[2], p) == was, "nothing of the pair was touched")
end

-- A refused save gives the reason there is: the partner there but not shown yet, or silent, is not "play with your partner"
function T.a_refused_save_says_why_while_the_partner_is_there()
  local disks = friends(2)
  local w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.lose = function(msg) return msg.t == "kv" end -- the host's proof does not arrive
  w.meet()
  w.frames(30)
  local host, guest = w.c[1], w.c[2]
  local ids = host:saves_view()
  assert(host.partner_present and not host:_pp_proved() and ids.apart == "unproved" and not ids.together, "there, not shown yet")
  for _, c in ipairs({ host, guest }) do
    local ok, why = c:cp_save(1)
    assert(ok == false and why == "slots save both games: your partner is not confirmed yet", tostring(why))
  end
  host.peer_silent = true
  local ok, why = host:cp_save(1)
  assert(ok == false and why == "slots save both games: your partner's game is not answering", tostring(why))
  assert(host:saves_view().apart == "silent")
  host.peer_silent, host.partner_present = false, false
  ok, why = host:cp_save(1)
  assert(ok == false and why == "slots save both games: play with your partner", tostring(why))
  assert(host:saves_view().apart == nil, "alone: the screen keeps its own words")
end

-- A host that skips the proof and just says which pair it is, asks for a save, a load and a file of it
function T.a_host_that_goes_on_without_the_proof_is_not_obeyed()
  local disks, p = friends(2)
  local was, id = print_of(disks[2], p), entry(disks[2], p).auto[1].id
  local w = world(2)
  w.app(1, stranger(p)); w.app(2, disks[2])
  local bad = w.c[1]
  function bad:_pp_hello(msg, _, _, go) go(msg) end
  function bad:_pp_proved() return true end
  function bad:_pp_refuses() return false end
  w.meet()
  for s, m in ipairs({ { t = "kp", p = p, ids = { id } }, { t = "kq", id = p .. "-10", s = 5, label = "auto" }, { t = "kn", id = id, s = 6 },
    { t = "kk", p = p, k = ("cd"):rep(32) }, { t = "kg", id = p .. "-10", s = 5, ok = true } }) do
    bad:send(bad:_with_ident(m))
    w.frames(20 + s)
  end
  w.frames(300)
  assert(print_of(disks[2], p) == was, "nothing of the pair was touched")
  assert(w.c[2].cp_pair ~= p, "and this game is not of it")
end

-- What was shown on one link says nothing on another, nor back to its sender
function T.a_proof_is_worth_nothing_a_second_time()
  local disks, p, w = friends(2)
  local a = w.c[1]
  local k, nonce = entry(disks[1], p).keys[1], { g = ("1"):rep(64), h = ("2"):rep(64) }
  local mac = a:_pp_mac(k, "guest", p, nonce, 1)
  assert(mac ~= a:_pp_mac(k, "host", p, nonce, 1), "the other side's")
  assert(mac ~= a:_pp_mac(k, "guest", p, { g = nonce.h, h = nonce.g }, 1), "the numbers of another link")
  assert(mac ~= a:_pp_mac(k, "guest", p, nonce, 2), "another seat")
  assert(mac ~= a:_pp_mac(k, "guest", "00000000", nonce, 1), "another pair")
  a.room = "OTHER"
  assert(mac ~= a:_pp_mac(k, "guest", p, nonce, 1), "another room")
end

-- The host's side of an answer: a stranger that names pair p answers the challenge with `forge(host, hostkv, nonce)` for a proof.
-- It refuses nothing the host sends it, as a hostile app would
local function answered(disks, p, forge)
  local disk = memfs(disks[1])
  local w = world(2)
  w.app(1, disk, { known = { [p] = "Ana" } }); w.app(2, stranger(p))
  w.c[2]._pp_refuses = function() return false end
  local hostkv, forged
  function w.forge(msg)
    if msg.t ~= "kv" then return end
    if type(msg.h) == "table" then hostkv = msg
    elseif msg.r and not forged then
      forged = true
      msg.r, msg.h = "ok", forge(w.c[1], hostkv, { g = hostkv.n, h = hostkv.q })
    end
  end
  local was = print_of(disk, p)
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  assert(forged and hostkv.p == p, "the host asked for the proof of the pair and got the answer")
  return w, disk, was
end

-- A proof counts only when it is the one of this pair, seat, pair of numbers and room, made with the pair's secret, by the guest
function T.a_forged_answer_gets_nothing_of_the_pair()
  local disks, p = friends(2)
  local key = entry(disks[1], p).keys[1]
  local function mac(k, role, pair, nonce, seat) return function(host) return host:_pp_mac(k, role, pair, nonce, seat) end end
  local cases = {
    { "random bytes", function() return sha.hex("no proof at all") end },
    { "another secret", function(host, _, n) return mac(("ab"):rep(32), "guest", p, n, 1)(host) end },
    { "another pair", function(host, _, n) return mac(key, "guest", p == "00000000" and "00000001" or "00000000", n, 1)(host) end },
    { "another seat", function(host, _, n) return mac(key, "guest", p, n, 2)(host) end },
    { "another number of the guest", function(host, _, n) return mac(key, "guest", p, { g = ("1"):rep(64), h = n.h }, 1)(host) end },
    { "another number of the host", function(host, _, n) return mac(key, "guest", p, { g = n.g, h = ("2"):rep(64) }, 1)(host) end },
    { "another room", function(host, _, n)
      local room = host.room
      host.room = "OTHER"
      local h = mac(key, "guest", p, n, 1)(host)
      host.room = room
      return h
    end },
    { "the host's own proof sent back", function(_, hostkv) return hostkv.h[1] end },
  }
  for _, case in ipairs(cases) do
    local w, disk, was = answered(disks, p, case[2])
    local what = "accepted: " .. case[1]
    assert(not w.c[1]:_pp_trusted(p, 1) and w.c[1].cp_pair ~= p, what)
    for _, m in ipairs(w.sent) do
      if m.t == "kp" or m.t == "kq" or m.t == "kn" or m.t == "kk" then
        local bf = m.bf -- the way back: the older pairs both name, which takes both players' yes (lib/coop/pairback.lua)
        m.bf = nil
        assert(not json.encode(m):find(p, 1, true), what .. ", " .. m.t)
        m.bf = bf
      end
    end
    assert(print_of(disk, p) == was, what .. ", the pair's saves changed")
  end
  -- the same way of answering with everything right is taken: what was refused above was refused for what it says
  local w = answered(disks, p, function(host, _, n) return mac(key, "guest", p, n, 1)(host) end)
  assert(w.c[1]:_pp_trusted(p, 1) and w.c[1].cp_pair == p, "the right proof")
end

-- What was shown of one pair says nothing of another: a host that is a new partner asks for things of the guest's pair with a friend
function T.a_host_of_another_pair_gets_nothing_of_the_friends()
  local disks, p = friends(2)
  local was, id = print_of(disks[2], p), entry(disks[2], p).auto[1].id
  local w = world(2)
  w.app(1, memfs()); w.app(2, disks[2])
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local q, bad = w.c[1].cp_pair, w.c[1]
  assert(q ~= p and w.c[2].cp_pair == q and w.c[2]:_pp_trusted(q), "a pair of their own")
  F.set_var(w.env[2], VAR, 7)
  for _, m in ipairs({ { t = "kn", id = id, s = 6 }, { t = "kq", id = p .. "-10", s = 5, label = "auto" },
    { t = "kg", id = p .. "-10", s = 5, ok = true }, { t = "kk", p = p, k = ("cd"):rep(32) }, { t = "kp", p = p, ids = { id } } }) do
    bad:send(bad:_with_ident(m))
    w.frames(30)
    assert(print_of(disks[2], p) == was, "the friend's pair changed by a " .. m.t)
    assert(w.c[2].cp_pair == q and F.var(w.env[2], VAR) == 7, "this game went to the friend's by a " .. m.t)
  end
end

-- The same seen by the host: a new partner that has its own pair names the host's pair with a friend afterwards
function T.a_guest_of_another_pair_that_names_the_friends_later_is_asked_for_the_proof()
  local disks, p = friends(2)
  local was = print_of(disks[1], p)
  local named = {}
  for _, a in ipairs(entry(disks[1], p).auto) do named[#named + 1] = a.id end
  local w = world(2)
  w.app(1, disks[1]); w.app(2, memfs())
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local host, bad = w.c[1], w.c[2]
  local q = host.cp_pair
  assert(q ~= p and host:_pp_trusted(q, 1), "a pair of their own")
  bad:send(bad:_with_ident({ t = "kl", p = { [p] = named }, q = ("3"):rep(64) })) -- no "v": as on a link that was shown already
  w.frames(Coop.CP_RETRY + 60)
  assert(not host:_pp_trusted(p, 1) and host.cp_pair ~= p and not host:saves_view().together, "the friend's pair without the proof")
  assert(print_of(disks[1], p) == was)
end

-- ---- pairs of before the secrets -----------------------------------------------------------------------------------------

local function legacy()
  local disks, p = friends(2)
  before_secrets(disks[1]); before_secrets(disks[2])
  return disks, p
end

function T.an_old_pair_is_asked_about_once_and_nothing_changes_until_the_answer()
  local disks, p = legacy()
  local was = { print_of(disks[1], p), print_of(disks[2], p) }
  local w = world(2)
  w.app(1, disks[1], { known = { [p] = "Ana" } }); w.app(2, disks[2], { known = { [p] = "Bea" } })
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local q = w.c[2]:saves_view().who
  assert(q and q.p == p and q.name == "Bea", "the guest's player is asked by name")
  assert(w.c[1]:_pp_who() == nil, "the host's waits for the guest's yes")
  assert(not w.c[1]:saves_view().together and not w.c[2]:saves_view().together)
  assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "nothing written meanwhile")
  assert(w.c[1]:cp_save(1) == false and w.c[2]:cp_save(1) == false, "no slot either")
  w.c[2]:cp_who(true)
  w.frames(60)
  q = w.c[1]:saves_view().who
  assert(q and q.p == p and q.name == "Ana", "then the host's")
  assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "still nothing written")
  w.c[1]:cp_who(true)
  w.frames(Coop.CP_RETRY + 60)
  local a, b = entry(disks[1], p), entry(disks[2], p)
  assert(a.keys and b.keys and a.keys[1] == b.keys[1], "the pair has its secret now")
  assert(w.c[1].cp_pair == p and w.c[2].cp_pair == p and w.c[1]:_pp_proved() and w.c[2]:_pp_proved())
  w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil and w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "never asked again")
end

function T.a_no_on_either_side_leaves_the_old_pair_as_it_is()
  for side = 1, 2 do
    local disks, p = legacy()
    local was = { print_of(disks[1], p), print_of(disks[2], p) }
    local w = world(2)
    w.app(1, disks[1]); w.app(2, disks[2])
    w.meet()
    w.frames(30)
    if side == 1 then w.c[2]:cp_who(true); w.frames(30) end
    assert(w.c[side]:cp_who(false), "asked")
    w.frames(Coop.CP_RETRY + 60)
    assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "the old pair as it was")
    local new = w.c[1].cp_pair
    assert(new and new ~= p and w.c[2].cp_pair == new and w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "they play on as a new pair")
    assert(entry(disks[1], new).keys[1] == entry(disks[2], new).keys[1], "with its secret")
  end
end

-- Only one device lost its secret (a copy from before it): both players are asked, the one that still has it is told that the other could
-- not show it, and after the two yeses the saves go on with a new secret
function T.a_device_put_back_to_before_the_secret_is_asked_about_on_both_sides()
  for side = 1, 2 do
    for _, yes in ipairs({ true, false }) do
      local disks, p = friends(2)
      before_secrets(disks[side])
      local was = { print_of(disks[1], p), print_of(disks[2], p) }
      local w = world(2)
      w.app(1, disks[1]); w.app(2, disks[2])
      w.meet()
      w.frames(Coop.CP_RETRY + 60)
      for _, k in ipairs({ 2, 1 }) do
        local q = w.c[k]:saves_view().who
        assert(q and q.p == p and (q.risk == true) == (k ~= side), "player " .. k .. " is asked, side " .. side)
        assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "nothing written before the two yeses")
        w.c[k]:cp_who(yes or k ~= side)
        w.frames(60)
        if w.c[1]:_pp_proved() then break end
      end
      w.frames(Coop.CP_RETRY + 60)
      assert(w.c[1].cp_pair == w.c[2].cp_pair and w.c[1]:_pp_proved() and w.c[2]:_pp_proved())
      if yes then
        assert(w.c[1].cp_pair == p and entry(disks[1], p).keys[1] == entry(disks[2], p).keys[1], "the pair, with one secret, side " .. side)
        assert(#entry(disks[3 - side], p).keys == 2, "and the one of before is kept")
      else
        assert(w.c[1].cp_pair ~= p and print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "as it was, side " .. side)
      end
    end
  end
end

-- Asked again and again by cutting the link: the question waits longer each time, and in the end it is a No
function T.a_question_about_a_partner_with_no_proof_does_not_come_back_for_ever()
  local disks, p = friends(2)
  local was = print_of(disks[1], p)
  local w = world(2)
  w.app(1, disks[1]); w.app(2, stranger(p))
  w.meet()
  local seen, at = 0, nil
  for _ = 1, 40 do
    w.frames(30)
    if w.c[2]:_pp_who() then w.c[2]:cp_who(true); w.frames(30) end
    if w.c[1]:_pp_proved() then break end
    if w.c[1]:_pp_who() then
      assert(at == nil or w.c[1].frame - at >= Coop.PP_AGAIN, "not at once")
      seen, at = seen + 1, w.c[1].frame
    end
    w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
    w.frames(900)
  end
  assert(seen == Coop.PP_ASKED, "put " .. seen .. " times")
  assert(w.c[1]:_pp_proved() and w.c[1].cp_pair ~= p and print_of(disks[1], p) == was, "then it is somebody else")
end

-- No save of the two is made while the question is open: each device keeps a copy of its own
function T.a_question_left_open_keeps_a_copy_of_each_game()
  local disks, p = legacy()
  local was = { print_of(disks[1], p), print_of(disks[2], p) }
  local w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  for k = 1, 2 do F.set_var(w.env[k], VAR, 9) end
  w.frames(Coop.CP_AWAY_FIRST + Coop.CP_RETRY)
  for k = 1, 2 do
    local before = index(disks[k]).before or {}
    assert(#before == 1 and before[1].away, "one copy, player " .. k)
    assert(print_of(disks[k], p) == was[k], "and nothing in the pair")
  end
end

-- ---- a partner with an older app -----------------------------------------------------------------------------------------

function T.an_older_partner_is_asked_about_once_and_nothing_changes_until_the_answer()
  for side = 1, 2 do -- side: ours. The older app is the guest's, then the host's
    local disks, p = friends(2)
    before_secrets(disks[3 - side])
    local was = print_of(disks[side], p)
    local w = world(2)
    for k = 1, 2 do w.app(k, disks[k], { older = k ~= side, known = { [p] = "Ana" } }) end
    w.meet()
    w.frames(Coop.CP_RETRY + 60)
    local me = w.c[side]
    assert(me.peer_bad == "build", "another version")
    local q = me:saves_view().who
    assert(q and q.p == p and q.name == "Ana", "asked, side " .. side)
    assert(print_of(disks[side], p) == was and not me:saves_view().together, "nothing written, nothing told to the portal")
    assert(me.partner_present and me:_synced() ~= nil, "and they are in the room together: nothing was refused")
    me:cp_who(true)
    w.frames(60)
    assert(me.cp_pair == p and me:saves_view().together, "the pair, side " .. side)
    -- its link drops: the answer stands while the app runs
    w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
    w.frames(1200)
    assert(me:_pp_who() == nil and me.cp_pair == p and me:saves_view().together, "not asked again, side " .. side)
    assert(entry(disks[side], p).keys, "the secret waits for the day both have it")
  end
end

function T.an_older_partner_that_is_not_the_friend_gets_a_new_pair_or_none()
  for side = 1, 2 do
    local disks, p = friends(2)
    before_secrets(disks[3 - side])
    local was = print_of(disks[side], p)
    local w = world(2)
    for k = 1, 2 do w.app(k, disks[k], { older = k ~= side }) end
    w.meet()
    w.frames(30)
    assert(w.c[side]:cp_who(false))
    w.frames(Coop.CP_RETRY + 60)
    assert(print_of(disks[side], p) == was and w.c[side].cp_pair ~= p, "as it was, side " .. side)
    if side == 1 then assert(w.c[2].cp_pair == w.c[1].cp_pair, "an older guest takes the new pair") end
  end
end

-- An older partner never met: nothing to protect, nothing to ask
function T.an_older_partner_never_met_is_not_asked_about()
  for side = 1, 2 do
    local w, disks = world(2), { memfs(), memfs() }
    for k = 1, 2 do w.app(k, disks[k], { older = k ~= side }) end
    w.meet()
    w.frames(60)
    assert(w.c[side]:_pp_who() == nil and w.c[side].cp_pair and w.c[1].cp_pair == w.c[2].cp_pair, "side " .. side)
  end
end

-- ---- messages lost, and the rest -----------------------------------------------------------------------------------------

-- The guest wrote the secret and the host never heard so: the next proof with it says it is there
function T.a_lost_answer_leaves_no_half_secret()
  local disks, w = { memfs(), memfs() }, world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.lose = function(m) return m.t == "kk" and m.h ~= nil end
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local p = w.c[1].cp_pair
  local a, b = entry(disks[1], p), entry(disks[2], p)
  assert(a.keys == nil and a.nkeys and b.keys and a.nkeys[1] == b.keys[1], "waiting in the host's list")
  w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  a = entry(disks[1], p)
  assert(w.c[1].cp_pair == p and a.keys and a.keys[1] == b.keys[1] and a.nkeys == nil, "in both now")
  assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil)
end

-- The secret itself was lost: the pair is still one of before the secrets, and is asked about as one
function T.a_lost_secret_is_given_again_after_the_question()
  local disks, w = { memfs(), memfs() }, world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.lose = function(m) return m.t == "kk" end
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local p = w.c[1].cp_pair
  assert(entry(disks[2], p).keys == nil)
  w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  assert(w.c[2]:cp_who(true)); w.frames(30)
  assert(w.c[1]:cp_who(true)); w.frames(60)
  assert(entry(disks[1], p).keys and entry(disks[1], p).keys[1] == entry(disks[2], p).keys[1] and w.c[1].cp_pair == p)
end

-- The host died before it heard that its secret had arrived, and the next day the other one makes the room: the secret is the same one
function T.a_secret_not_confirmed_is_shown_by_whoever_joins()
  local disks, w = { memfs(), memfs() }, world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.lose = function(m) return m.t == "kk" and m.h ~= nil end
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  local p = w.c[1].cp_pair
  assert(entry(disks[1], p).keys == nil and entry(disks[1], p).nkeys and entry(disks[2], p).keys, "only one knows that both have it")
  w = world(2)
  w.app(1, disks[2]); w.app(2, disks[1])
  w.meet()
  w.frames(60)
  assert(w.c[1].cp_pair == p and w.c[2].cp_pair == p and w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "the same pair")
  assert(entry(disks[1], p).keys[1] == entry(disks[2], p).keys[1], "and now both know")
end

-- The question left open while they play: the "yes" goes back to the newest save, and what they played meanwhile is a save of both
function T.a_late_yes_keeps_what_was_played_before_it()
  local disks, p = legacy()
  local w = world(2)
  w.app(1, disks[1]); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  for k = 1, 2 do F.set_var(w.env[k], VAR, 7) end -- played on
  w.frames(Coop.CP_RETRY + 60)
  w.c[2]:cp_who(true); w.frames(30)
  w.c[1]:cp_who(true); w.frames(Coop.CP_RETRY + 60)
  local both = nil
  for _, e in ipairs(entry(disks[1], p).auto) do if e.pre and w.c[1].cp_both[e.id] then both = e.id end end
  assert(both, "the games before the load are a save of the pair")
  for k = 1, 2 do
    assert(disks[k].files["cp/" .. both .. ".ss"], "on both devices, " .. k)
    assert(F.var(w.env[k], VAR) ~= 7, "back in the newest save, " .. k)
  end
  assert(w.c[1]:cp_load(both), "and they can go back to it together")
  w.frames(Coop.CP_RETRY + 60)
  for k = 1, 2 do assert(F.var(w.env[k], VAR) == 7, "both are there again, " .. k) end
end

function T.a_lost_challenge_is_said_again()
  local disks, p = friends(2)
  local w, lost = world(2), 0
  w.app(1, disks[1]); w.app(2, disks[2])
  w.lose = function(m) if m.t == "kv" and lost == 0 then lost = 1; return true end end
  w.meet()
  w.frames(60)
  assert(lost == 1 and not w.c[1]:_pp_proved())
  w.frames(Coop.PP_RETRY + 60)
  assert(w.c[1]:_pp_proved() and w.c[2]:_pp_proved() and w.c[2].cp_pair == p)
end

-- Two games on one device (seats): nobody else can be there
function T.two_games_of_one_device_are_not_asked()
  local disks, p = legacy()
  local w = world(2)
  w.app(1, disks[1], { same = true }); w.app(2, disks[2], { same = true })
  w.meet()
  w.frames(60)
  assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil and w.c[1].cp_pair == p and w.c[1]:_pp_proved())
  assert(entry(disks[1], p).keys, "and their pair has its secret, for the day one of them moves to another device")
end

-- A friend whose joint saves are gone from this device is still in the list of friends: its name is not anybody's
function T.a_friend_with_no_save_here_is_still_asked_about()
  local w = world(2)
  local disks = { memfs(), stranger("0badcafe") }
  w.app(1, disks[1], { known = { ["0badcafe"] = "Ana" }, pair = "0badcafe" }); w.app(2, disks[2])
  w.meet()
  w.frames(60)
  assert(w.c[2]:cp_who(true)); w.frames(30) -- its own player says yes, of course
  assert(w.c[1]:_pp_who() and w.c[1]:_pp_who().name == "Ana" and w.c[1].cp_pair == nil, "ours is asked")
  assert(w.c[1]:saves_view().p == nil and w.c[1]:saves_view().who.name == "Ana", "and the portal is told no pair before the answer")
end

-- The store keeps the secrets through a write and a read, and only good ones
function T.the_store_keeps_the_secrets_of_a_pair()
  local disk = memfs()
  local s = checkpoint.open("cp/", disk)
  local k = {}
  for i = 1, 5 do k[i] = string.format("%064x", i) end
  for i = 1, 5 do assert(s:add_key("0badcafe", k[i])) end
  s = checkpoint.open("cp/", disk)
  local keys = s:keys("0badcafe")
  assert(#keys == checkpoint.KEYS and keys[1] == k[5] and keys[3] == k[3], "the newest ones")
  assert(s:holds("0badcafe") and s:announce()["0badcafe"], "a pair with no save yet is told too")
  local i = index(disk)
  i.pairs["0badcafe"].keys = { "short", 7, k[1]:upper():gsub("0", "G"), k[2] }
  disk.files[INDEX] = json.encode(i)
  keys = checkpoint.open("cp/", disk):keys("0badcafe")
  assert(#keys == 1 and keys[1] == k[2])
  -- met once and never saved: a limit on how many are kept
  s = checkpoint.open("cp/", memfs())
  for n = 1, 30 do s:add_key(string.format("%08x", n), k[1]) end
  local count = 0
  for _ in pairs(s.idx.pairs) do count = count + 1 end
  assert(count <= checkpoint.BARE_KEYS + 1, "kept " .. count)
end

-- ---- three players -------------------------------------------------------------------------------------------------------

local function settled(w, p)
  for k = 1, 3 do
    if not (w.c[k].cp_pair == p and w.c[k]:_pp_proved() and w.c[k]:_pp_who() == nil) then return false end
  end
  return true
end

function T.three_players_share_one_secret_and_come_back_by_it()
  local disks, p, w = friends(3)
  local key = entry(disks[1], p).keys
  for k = 2, 3 do
    local have = false
    for _, x in ipairs(entry(disks[k], p).keys or {}) do if key and x == key[1] then have = true end end
    assert(have, "player " .. k .. " has the newest secret")
  end
  no_leak(w, disks)
  w = world(3)
  for k = 1, 3 do w.app(k, disks[k]) end
  w.meet()
  w.frames(90)
  assert(settled(w, p), "all three shown to be of the pair, nobody asked")
  w.relay.drop(w.c[3].sock); w.c[3]:disconnect("lost", "test")
  w.frames(1200)
  assert(settled(w, p), "and after a cut")
  assert(next(no_leak(w, disks)) == nil, "the secret stays home")
end

-- Two that share a pair, or one that has one with somebody else, get a friend who has nothing yet: the pair they make has its secret on
-- every device from the first day, so nobody is asked on the next one, whoever makes the room
function T.a_new_friend_of_somebody_with_a_pair_gets_the_secret_too()
  for n = 2, 3 do
    local old = friends(2)
    local disks = n == 2 and { old[1], memfs() } or { old[1], old[2], memfs() }
    local w = world(n)
    for k = 1, n do w.app(k, disks[k]) end
    w.meet()
    w.frames(Coop.CP_RETRY + 90)
    local new = w.c[1].cp_pair
    for k = 1, n do
      assert(w.c[k].cp_pair == new and w.c[k]:_pp_proved(), "one pair, " .. k .. " of " .. n)
      local key = entry(disks[k], new) and entry(disks[k], new).keys
      assert(key and key[1] == entry(disks[1], new).keys[1], "player " .. k .. " of " .. n .. " has the secret")
    end
    no_leak(w, disks)
    w = world(n)
    for k = 1, n do w.app(k, disks[n + 1 - k]) end
    w.meet()
    w.frames(90)
    for k = 1, n do assert(w.c[k]:_pp_who() == nil and w.c[k].cp_pair == new and w.c[k]:_pp_proved(), "the next day nobody is asked, " .. k .. " of " .. n) end
  end
end

function T.a_stranger_in_the_third_seat_touches_nothing_of_the_three()
  local disks, p = friends(3)
  local function days_ago() -- a load is dated too, and within one second the ids would decide which pair is the newest
    for k = 1, 3 do
      local i = index(disks[k])
      for _, e in ipairs(i.pairs[p].auto) do e.t = e.t - 300000 end
      disks[k].files[INDEX] = json.encode(i)
    end
  end
  days_ago()
  local was = { print_of(disks[1], p), print_of(disks[2], p) }
  local w = world(3)
  w.app(1, disks[1]); w.app(2, disks[2]); w.app(3, stranger(p, ("ab"):rep(32)))
  w.meet()
  w.frames(30)
  assert(w.c[3]:cp_who(true)); w.frames(Coop.CP_RETRY + 90)
  assert(w.c[1]:saves_view().who.risk and w.c[1]:saves_view().who.seat == 2, "the host's player is asked about the third")
  assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "nothing meanwhile")
  assert(w.c[1]:cp_who(false)); w.frames(Coop.CP_RETRY + 90)
  assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "the friends' saves as they were")
  local new = w.c[1].cp_pair
  assert(new and new ~= p and settled(w, new), "the three of the room are a new pair")
  days_ago()
  -- the first two share both pairs now, and take the newest while the third has not come: it is the third who says which
  w = world(3)
  for k = 1, 3 do w.app(k, disks[k]) end
  w.meet(2)
  w.frames(90)
  assert(w.c[1].cp_pair == new and w.c[1]:_pp_proved(), "the two of them, in the newest")
  w.enter(3)
  w.frames(90)
  assert(settled(w, p), "and the friends are the friends")
  assert(w.c[1].cp_both[p .. "-1"] and w.c[3].cp_both[p .. "-1"], "with the saves the three have")
end

function T.three_players_of_before_the_secrets_are_asked_once()
  local disks, p = friends(3)
  for k = 1, 3 do before_secrets(disks[k]) end
  local was = {}
  for k = 1, 3 do was[k] = print_of(disks[k], p) end
  local w = world(3)
  for k = 1, 3 do w.app(k, disks[k]) end
  w.meet()
  w.frames(Coop.CP_RETRY + 60)
  for k = 1, 3 do assert(print_of(disks[k], p) == was[k], "nothing written before the answers, " .. k) end
  local asked = 0
  for _ = 1, 12 do
    for k = 1, 3 do if w.c[k]:_pp_who() then asked = asked + 1; w.c[k]:cp_who(true) end end
    w.frames(30)
  end
  assert(settled(w, p), "one pair again")
  assert(asked <= 4, "asked " .. asked .. " times: each guest once, the host once per guest")
  local key = entry(disks[1], p).keys[1]
  for k = 2, 3 do assert(table.concat(entry(disks[k], p).keys, " "):find(key, 1, true), "the newest secret in " .. k) end
end

-- Two of the three updated first and have a secret; the third updates later, and makes the room as often as it joins it
function T.the_last_of_three_to_update_keeps_the_saves_of_the_three()
  for late = 1, 3 do
    local disks, p = friends(3)
    before_secrets(disks[late])
    for day = 1, 2 do
      local w = world(3)
      for k = 1, 3 do w.app(k, disks[k]) end
      w.meet()
      w.frames(60)
      local asked = 0
      for _ = 1, 12 do
        for k = 1, 3 do if w.c[k]:_pp_who() then asked = asked + 1; w.c[k]:cp_who(true) end end
        w.frames(30)
      end
      assert(settled(w, p), "the pair of the three, late " .. late .. ", day " .. day)
      assert(day == 1 or asked == 0, "asked once, late " .. late .. ": " .. asked)
    end
  end
end

-- Every guest has to have shown the proof, not the first one alone: the third comes in and its hello has not arrived yet
function T.the_third_seat_counts_before_it_has_said_hello()
  local disks, p = friends(3)
  local w = world(3)
  w.app(1, disks[1]); w.app(2, disks[2]); w.app(3, stranger(p))
  w.meet(2)
  w.frames(Coop.CP_RETRY + 60)
  local host = w.c[1]
  assert(host.cp_pair == p and host:_pp_proved(), "the two friends")
  local was = print_of(disks[1], p)
  function w.lose(msg) return msg.t == "kl" end
  w.enter(3)
  w.sent = {}
  host:_cp_due("start")
  w.frames(Coop.CP_RETRY * 2)
  assert(not host:_pp_waiting() and host:_pp_trusted(p, 1) and not host:_pp_trusted(p, 2), "the second guest has shown nothing")
  assert(not host:_pp_proved() and not host:saves_view().together and not host:cp_save(1), "not the three of the pair")
  for _, m in ipairs(w.sent) do assert(m.t ~= "kq", "no save of the pair is asked for") end
  assert(print_of(disks[1], p) == was)
end

-- A guest that says again it has not seen the proof is asked again, and until it answers nothing of the pair is saved or loaded
function T.nothing_is_saved_while_an_answer_is_waited_for()
  local _, p, w = friends(3)
  local host, two = w.c[1], w.c[2]
  function w.lose(msg) return msg.t == "kv" and msg.r ~= nil end -- its answer is on the way
  two.pp.g = nil
  two:_cp_hello()
  w.frames(10)
  assert(host:_pp_waiting() and host.cp_pair == p and host:_pp_trusted(p, 1) and host:_pp_trusted(p, 2), "only the wait is left")
  assert(not host:_pp_proved() and not host:saves_view().together and not host:cp_save(1), "not while it waits")
  w.lose = nil
  w.frames(Coop.PP_RETRY + 60)
  assert(not host:_pp_waiting() and host:_pp_proved() and host:saves_view().together, "and again once it answered")
end

-- ---- the way back to the saves of before (lib/coop/pairback.lua) ---------------------------------------------------------

-- A test with short waits: nobody has to sit through the two minutes of a question
local function brief(fn)
  local was = { Coop.WB_ANSWER, Coop.WB_AGAIN, Coop.WB_CALM }
  Coop.WB_ANSWER, Coop.WB_AGAIN, Coop.WB_CALM = 600, 900, 600
  local ok, err = xpcall(fn, debug.traceback)
  Coop.WB_ANSWER, Coop.WB_AGAIN, Coop.WB_CALM = table.unpack(was)
  if not ok then error(err, 0) end
end

-- Two (or three) players that left pair p for a new one and play on in it, together, with a joint save of it. how: "legacy", one of
-- them said No and no device has a secret of p; "lost", the same with the secret on the device of player 3 - side alone; "fresh", a
-- NEW GAME, and all have the secret. The older saves have 0 in VAR, the new game 7
local function parted(how, side, n)
  local disks, p, w = friends(n or 2)
  n = n or 2
  if how == "fresh" then
    w.c[1].cp_fresh = true
    w.c[1]:_cp_due("start")
    w.frames(Coop.CP_GIFT_QUIET + Coop.CP_RETRY + 60)
  else
    for k = 1, n do if how == "legacy" or k == side then before_secrets(disks[k]) end end
    w = world(n)
    for k = 1, n do w.app(k, disks[k], { known = { [p] = "Ana" } }) end
    w.meet()
    w.frames(60)
    for _ = 1, 6 do -- the guests say yes and the host no
      for k = n, 2, -1 do if w.c[k]:_pp_who() then w.c[k]:cp_who(true) end end
      w.frames(10)
      if w.c[1]:_pp_who() then w.c[1]:cp_who(false) end
      w.frames(10)
    end
    w.frames(Coop.CP_RETRY + 60)
  end
  local new = w.c[1].cp_pair
  for k = 1, n do
    assert(new and new ~= p and w.c[k].cp_pair == new and w.c[k]:_pp_proved(), "a pair of their own")
    F.set_var(w.env[k], VAR, 7)
    for _, e in ipairs(w.c[k].cp.idx.pairs[p].auto) do e.t = e.t - 10 end -- another day: a test makes both within one second
    w.c[k].cp:flush()
  end
  w.sent = {}
  return disks, p, new, w
end

local function offers(c, p)
  for _, b in ipairs(c:saves_view().backs or {}) do if b.p == p then return b end end
  return nil
end
local function var_of(w, k) return F.var(w.env[k], VAR) end

-- They are where they were: the pair, the games, and nothing of either pair written
local function stayed(w, p, was, disks, new)
  for k = 1, w.n do
    assert(w.c[k].cp_pair == new and w.c[k]:_pp_proved(), "still in the new pair, " .. k)
    assert(var_of(w, k) == 7, "and in the same game, " .. k)
    assert(print_of(disks[k], p) == was[k], "the older saves as they were, " .. k)
    assert(w.c[k].pp.back == nil and w.c[k].pp.turn == nil and w.c[k]:saves_view().back == nil, "and nothing waits, " .. k)
  end
end

function T.both_say_yes_and_the_two_go_back_and_lose_nothing()
  for _, how in ipairs({ "legacy", "fresh", "lost" }) do
    for by = 1, 2 do
      local tag = how .. ", asked by " .. by
      local disks, p, new, w = parted(how, 1)
      for k = 1, 2 do assert(offers(w.c[k], p), "offered to player " .. k .. ", " .. tag) end
      local was = { print_of(disks[1], p), print_of(disks[2], p) }
      if by == 2 and how ~= "fresh" then -- the host's player said No a moment ago: only its own press opens that again while the app runs
        assert(w.c[2]:cp_back(p))
        w.frames(30)
        assert(w.c[1]:_pp_who() == nil and w.c[1].cp_pair == new and w.c[2].cp_pair == new, "a No is a No, " .. tag)
        w.c[1].pp.no = {}
      end
      assert(w.c[by]:cp_back(p))
      w.frames(30)
      assert(w.c[by]:saves_view().back == "asked" or w.c[by]:_pp_who(), "it waits for the other, " .. tag)
      assert(w.c[1]:cp_save(1) == false and w.c[2]:cp_save(1) == false, "no save meanwhile")
      for _ = 1, 4 do
        for k = 1, 2 do
          local q = w.c[k]:saves_view().who
          if q then
            assert(q.back and q.p == p and (q.risk == true) == (how == "lost" and k == 2), "what is asked of player " .. k .. ", " .. tag)
            assert(k ~= by or q.risk, "who asked for it is asked only when at risk, " .. tag)
            assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2], "nothing before the last yes, " .. tag)
            assert(var_of(w, 1) == 7 and var_of(w, 2) == 7)
            w.c[k]:cp_who(true)
          end
        end
        w.frames(20)
      end
      w.frames(Coop.CP_GIFT_QUIET + 300)
      local kept
      for k = 1, 2 do
        assert(w.c[k].cp_pair == p and w.c[k]:_pp_proved() and w.c[k]:saves_view().together, "the pair of before, player " .. k .. ", " .. tag)
        assert(var_of(w, k) == 0, "and its game, player " .. k .. ", " .. tag)
        for _, e in ipairs(entry(disks[k], new).auto) do if e.pre then kept = kept or e.id; assert(e.id == kept) end end
        assert(kept and type(disks[k].files["cp/" .. kept .. ".ss"]) == "table", "the game they left is a save of both, player " .. k .. ", " .. tag)
        assert(offers(w.c[k], new), "and can be gone back to in its turn, player " .. k .. ", " .. tag)
      end
      assert(entry(disks[1], p).keys[1] == entry(disks[2], p).keys[1], "one secret in both, " .. tag)
      no_leak(w, disks)
      -- another day: their pair by its proof, nobody asked, and then back to the other game
      w = world(2)
      w.app(1, disks[1]); w.app(2, disks[2])
      w.meet()
      w.frames(120)
      for k = 1, 2 do assert(w.c[k].cp_pair == p and w.c[k]:_pp_proved() and not w.c[k]:_pp_who() and var_of(w, k) == 0, "the next day, " .. tag) end
      assert(w.c[1]:cp_back(new))
      w.frames(30)
      assert(w.c[2]:cp_who(true))
      w.frames(Coop.CP_GIFT_QUIET + 300)
      for k = 1, 2 do assert(w.c[k].cp_pair == new and var_of(w, k) == 7, "and back again, " .. tag) end
    end
  end
end

function T.a_no_to_the_older_saves_changes_nothing_and_is_not_asked_again() brief(function()
  for by = 1, 2 do
    local disks, p, new, w = parted("fresh")
    local was = { print_of(disks[1], p), print_of(disks[2], p) }
    local other = 3 - by
    assert(w.c[by]:cp_back(p))
    w.frames(30)
    assert(w.c[other]:cp_who(false))
    w.frames(30)
    stayed(w, p, was, disks, new)
    for _ = 1, 2 do -- as often as the other one asks
      if by == 2 then
        assert(w.c[by]:cp_back(p))
        w.frames(Coop.WB_AGAIN + 30)
      else
        assert(w.c[by]:cp_back(p))
        w.frames(30)
      end
      assert(w.c[other]:_pp_who() == nil, "not asked a second time")
      stayed(w, p, was, disks, new)
    end
    -- the one that said No changes its mind: its own press is its yes, and the other one is asked
    assert(w.c[other]:cp_back(p))
    w.frames(30)
    assert(w.c[by]:cp_who(true))
    w.frames(Coop.CP_GIFT_QUIET + 300)
    for k = 1, 2 do assert(w.c[k].cp_pair == p and var_of(w, k) == 0, "a No is never final") end
  end
end) end

function T.a_question_nobody_answers_ends_by_itself() brief(function()
  for by = 1, 2 do
    local disks, p, new, w = parted("fresh")
    local was = { print_of(disks[1], p), print_of(disks[2], p) }
    assert(w.c[by]:cp_back(p))
    w.frames(Coop.WB_ANSWER + 100)
    stayed(w, p, was, disks, new)
    if by == 2 then -- the guest asks for it again at once: the host's player is left in peace for a while
      assert(w.c[2]:cp_back(p))
      w.frames(30)
      assert(w.c[1]:_pp_who() == nil and w.c[1].cp_pair == new, "not yet")
    end
    w.frames(Coop.CP_TIMER)
    assert(#entry(disks[1], new).auto > 1, "and the autosaves go on")
  end
end) end

-- One of the two takes the older saves of the other's device: without the secret, only that player's yes to a plain warning opens them
function T.a_stranger_that_asks_for_the_older_saves_gets_them_only_by_the_owners_yes() brief(function()
  for host = 1, 2 do
    for _, key in ipairs({ false, ("ab"):rep(32) }) do
      local disks, p = friends(2)
      local w = world(2)
      local thief = stranger(p, key or nil)
      local me, them = host, 3 - host
      w.app(me, disks[1], { known = { [p] = "Ana" } }); w.app(them, thief)
      w.meet()
      for _ = 1, 4 do
        w.frames(30)
        if w.c[them]:_pp_who() then w.c[them]:cp_who(true) end
        if w.c[me]:_pp_who() then w.c[me]:cp_who(false) end
      end
      w.frames(Coop.CP_RETRY + 60)
      local new, was = w.c[me].cp_pair, print_of(disks[1], p)
      assert(new and new ~= p)
      -- after the No it is refused with nobody asked
      if w.c[them]:cp_back(p) then w.frames(Coop.WB_AGAIN + 30) end
      if w.c[them]:_pp_who() then w.c[them]:cp_who(true); w.frames(60) end
      assert(w.c[me]:_pp_who() == nil and w.c[me].cp_pair == new, "refused in silence")
      -- in a later run of the app the player is asked, with the warning
      w.c[me].pp.no, w.c[me].pp.back_at = {}, {}
      assert(w.c[them]:cp_back(p))
      w.frames(30)
      if w.c[them]:_pp_who() then w.c[them]:cp_who(true); w.frames(30) end
      local q = w.c[me]:saves_view().who
      assert(q and q.back and q.risk and q.name == "Ana", "told that it could not show the secret")
      assert(print_of(disks[1], p) == was)
      w.c[me]:cp_who(false)
      w.frames(60)
      assert(w.c[me].cp_pair == new and print_of(disks[1], p) == was)
      assert(w.c[me]:cp_back(p))
      for _ = 1, 3 do w.frames(30); if w.c[them]:_pp_who() then w.c[them]:cp_who(true) end end
      q = w.c[me]:saves_view().who
      assert(q and q.back and q.risk, "asked all the same")
      w.c[me]:cp_who(false)
      w.frames(60)
      assert(w.c[me].cp_pair == new and print_of(disks[1], p) == was, "as it was")
    end
  end
end) end

-- An older app (or one that says it is): no way back is offered across versions, and asking for it does nothing
function T.an_older_partner_cannot_ask_for_the_older_saves()
  for side = 1, 2 do
    local disks, p = friends(2)
    before_secrets(disks[3 - side])
    local w = world(2)
    for k = 1, 2 do w.app(k, disks[k], { older = k ~= side }) end
    w.meet()
    w.frames(30)
    assert(w.c[side]:cp_who(false))
    w.frames(Coop.CP_RETRY + 60)
    local me, was = w.c[side], print_of(disks[side], p)
    local pair = me.cp_pair
    assert(me:saves_view().backs == nil and me:cp_back(p) == false, "not offered")
    local n, id = ("1"):rep(64), entry(disks[side], p).auto[1].id
    for _, m in ipairs({ { s = "want" }, { s = "ask", q = n }, { s = "hi", n = n, q = n, h = {} }, { s = "who", n = n, h = {} }, { s = "yes", n = n },
      { s = "end", ok = true, n = n } }) do
      m.t, m.p = "kr", p
      w.c[3 - side]:send(m)
      w.frames(10)
    end
    w.c[3 - side]:send({ t = "kn", id = id, from = "x" })
    w.frames(60)
    assert(me:_pp_who() == nil and me.pp.back == nil and me.pp.turn == nil and me.cp_pair == pair, "nothing happens, side " .. side)
    assert(print_of(disks[side], p) == was)
  end
end

function T.both_ask_for_it_at_the_same_moment()
  local disks, p, new, w = parted("fresh")
  assert(w.c[1]:cp_back(p) and w.c[2]:cp_back(p))
  w.frames(30)
  assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil, "each has said it already")
  w.frames(Coop.CP_GIFT_QUIET + 300)
  for k = 1, 2 do assert(w.c[k].cp_pair == p and var_of(w, k) == 0) end
  assert(entry(disks[1], new).auto[1].pre)
end

-- The link goes at each step: they stay in the game they were in, or both are in the older one. Never one in each
function T.a_cut_at_any_step_of_the_way_back_leaves_the_two_in_one_game() brief(function()
  local steps = { "want", "ask", "hi", "who", "yes", "end", "kk", "kq", "ky", "kg", "kp", "kn", "kd" }
  local backs = 0
  for _, step in ipairs(steps) do
    local disks, p, new, w = parted("fresh")
    local cut = false
    w.lose = function(m)
      cut = cut or m.s == step or m.t == step
      return cut
    end
    assert(w.c[2]:cp_back(p))
    local function on(count)
      for _ = 1, count / 5 do
        w.frames(5)
        if cut and w.lose then
          w.lose = nil
          w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
        end
      end
    end
    on(30)
    if w.c[1]:_pp_who() then w.c[1]:cp_who(true) end
    on(Coop.CP_GIFT_QUIET + 1200)
    assert(cut, "the step came: " .. step)
    w.frames(1200)
    local at, v = w.c[1].cp_pair, var_of(w, 1)
    assert(w.c[1]:_pp_who() == nil and w.c[2]:_pp_who() == nil and w.c[1]:_pp_proved() and w.c[2]:_pp_proved(), "together, cut at " .. step)
    assert(w.c[2].cp_pair == at and var_of(w, 2) == v and v == (at == p and 0 or 7), "in one game, cut at " .. step)
    assert(ids(entry(disks[1], p)):find(p .. "-1", 1, true) and ids(entry(disks[1], new)) ~= "", "and both pairs have their saves")
    if at == p then backs = backs + 1 end
    if at ~= p then -- and it can be asked for again
      w.frames(Coop.WB_AGAIN)
      assert(w.c[1]:cp_back(p), "again, after a cut at " .. step)
      w.frames(30)
      assert(w.c[2]:cp_who(true), "asked, after a cut at " .. step)
      w.frames(Coop.CP_GIFT_QUIET + 300)
      for k = 1, 2 do assert(w.c[k].cp_pair == p and var_of(w, k) == 0, "back, after a cut at " .. step) end
    end
  end
  assert(backs < #steps)
end) end

-- What was said for one question says nothing for the next, and nobody's words come back as another's
function T.what_was_said_for_one_question_is_worth_nothing_for_another()
  local disks, p, new, w = parted("fresh")
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  local old = {}
  for _, m in ipairs(w.sent) do if m.t == "kr" then old[m.s] = json.decode(json.encode(m)) end end
  -- the yes is lost, and the link with it
  w.lose = function(m) if m.s == "yes" then old.yes = json.decode(json.encode(m)); return true end end
  assert(w.c[2]:cp_who(true))
  w.frames(10)
  assert(old.hi and old.who and old.yes and old.yes.h, "every step seen")
  w.lose = nil
  w.relay.drop(w.c[2].sock); w.c[2]:disconnect("lost", "test")
  w.frames(1200)
  local was = { print_of(disks[1], p), print_of(disks[2], p) }
  stayed(w, p, was, disks, new)
  -- the same words again with no question, then in a new one whose real answer is kept back
  local function say_all()
    for _, m in ipairs({ old.hi, old.yes }) do w.c[2]:send(m) end
    for _, m in ipairs({ old.who, { t = "kr", s = "end", ok = true, p = p, n = old.hi.q, h = old.yes.h } }) do w.c[1]:send(m) end
    w.frames(20)
  end
  say_all()
  stayed(w, p, was, disks, new)
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  assert(w.c[2]:_pp_who())
  say_all()
  assert(w.c[1].pp.turn == nil and w.c[2].cp_pair == nil, "an old yes is no yes")
  -- a host's proofs sent back to it as a guest's, and its own numbers
  local b = w.c[1].pp.back
  w.c[2]:send({ t = "kr", s = "yes", p = p, n = b.n, h = old.who.h[1] })
  w.c[2]:send({ t = "kr", s = "yes", p = p, n = b.n })
  w.frames(20)
  assert(w.c[1].pp.turn == nil, "nor its own words, nor a yes with no proof from who showed the secret")
  assert(print_of(disks[1], p) == was[1] and print_of(disks[2], p) == was[2])
end

-- Somebody between the two who changes what they say: it can end the question, never answer it
function T.a_relay_in_the_middle_cannot_say_yes_for_anybody() brief(function()
  for _, what in ipairs({ "no_proofs", "false_proofs", "a_yes", "an_end", "another_pair" }) do
    local disks, p, new, w = parted("fresh")
    local was = { print_of(disks[1], p), print_of(disks[2], p) }
    w.forge = function(m)
      if m.t ~= "kr" then return end
      if what == "no_proofs" and (m.s == "hi" or m.s == "who") then m.h = {} end
      if what == "false_proofs" and m.h then m.h = m.s == "yes" and ("0"):rep(64) or { ("0"):rep(64) } end
      if what == "a_yes" and m.s == "no" then m.s = "yes" end
      if what == "an_end" and m.s == "end" then m.ok = true end
      if what == "another_pair" and m.s == "who" then m.p = "0badcafe" end
    end
    assert(w.c[1]:cp_back(p))
    w.frames(30)
    local q = w.c[2]:saves_view().who
    if what == "no_proofs" or what == "false_proofs" then
      assert(q and q.risk, "as with a stranger: the player is warned, " .. what)
    end
    if w.c[2]:_pp_who() then w.c[2]:cp_who(false) end
    w.frames(60)
    assert(w.c[1].pp.turn == nil and var_of(w, 1) == 7 and var_of(w, 2) == 7, what)
    w.frames(4 * Coop.WB_ANSWER)
    for k = 1, 2 do assert(print_of(disks[k], p) == was[k] and var_of(w, k) == 7, "nothing given, " .. what) end
    assert(w.c[1].cp_pair == new and w.c[2].cp_pair == new, "and the game goes on, " .. what)
  end
end) end

-- The partner is in a menu for as long as there is: they stay, and it is told
function T.with_no_calm_moment_they_stay_where_they_are() brief(function()
  local disks, p, new, w = parted("fresh")
  local still = w.c[2]._cp_still
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  w.c[2]._cp_still = function() return false end
  assert(w.c[2]:cp_who(true))
  w.frames(Coop.WB_CALM + 900)
  assert(w.c[1].cp_pair == new and w.c[2].cp_pair == new and var_of(w, 1) == 7 and var_of(w, 2) == 7 and w.c[1].pp.turn == nil, "in the game they were in")
  w.c[2]._cp_still = still
  w.frames(Coop.CP_TIMER)
  assert(#entry(disks[2], new).auto > 1, "whose autosaves go on")
end) end

function T.three_players_go_back_only_when_the_three_say_yes()
  for _, says in ipairs({ "yes", "no", "leaves" }) do
    for by = 1, 3 do
      local disks, p, new, w = parted("fresh", nil, 3)
      local was = {}
      for k = 1, 3 do assert(offers(w.c[k], p), "offered to " .. k); was[k] = print_of(disks[k], p) end
      assert(w.c[by]:cp_back(p))
      w.frames(30)
      local last = by == 3 and 2 or 3
      for _ = 1, 3 do
        for k = 3, 1, -1 do
          if w.c[k]:_pp_who() and k ~= last then assert(k ~= by); w.c[k]:cp_who(true) end
        end
        w.frames(20)
      end
      for k = 1, 3 do assert(w.c[k].pp.turn == nil and print_of(disks[k], p) == was[k], "nothing with one answer missing") end
      if says == "leaves" then
        w.relay.drop(w.c[last].sock); w.c[last]:disconnect("lost", "test")
        w.frames(1200)
      else
        assert(w.c[last]:cp_who(says == "yes"))
        w.frames(20)
        if w.c[1]:_pp_who() then w.c[1]:cp_who(true) end
        w.frames(Coop.CP_GIFT_QUIET + 400)
      end
      if says == "yes" then
        for k = 1, 3 do
          assert(w.c[k].cp_pair == p and w.c[k]:_pp_proved() and var_of(w, k) == 0, "player " .. k .. " is back, asked by " .. by)
          assert(offers(w.c[k], new) and entry(disks[k], new).auto[1].pre, "with the game they left kept, " .. k)
        end
      else
        stayed(w, p, was, disks, new)
      end
    end
  end
end

-- A NEW GAME nobody has saved yet, and the way back asked for in it: when the two cannot be saved together, the new game keeps the pair
-- it got for itself and never goes into the one they left
function T.a_new_game_that_does_not_get_there_is_not_written_over_the_pair_it_left() brief(function()
  for _, where in ipairs({ "busy", "title" }) do
    local disks, p, left, w = parted("fresh")
    w.c[1].cp_fresh = true
    assert(w.c[1]:cp_back(p))
    w.frames(30)
    local was = { print_of(disks[1], left), print_of(disks[2], left) }
    local calm, load = w.c[2]._cp_still, w.c[2]._cp_can_load
    w.c[2]._cp_still = function() return false end
    w.c[2]._cp_can_load = function() return false end
    if where == "title" then w.c[1]._wb_playing = function() return false, true end end
    assert(w.c[2]:cp_who(true))
    w.frames(Coop.WB_CALM + 900)
    assert(w.c[1].pp.turn == nil and w.c[1].cp_pair ~= p, "they did not get there, " .. where)
    w.c[2]._cp_still, w.c[2]._cp_can_load = calm, load
    w.frames(Coop.CP_TIMER + Coop.CP_RETRY)
    for k = 1, 2 do
      assert(w.c[k].cp_pair ~= left and w.c[k].cp_pair ~= p and w.c[k].cp_pair == w.c[1].cp_pair, "a pair of its own, " .. k .. ", " .. where)
      assert(print_of(disks[k], left) == was[k], "the game they had left is as it was, " .. k .. ", " .. where)
      assert(#entry(disks[k], w.c[k].cp_pair).auto > 0, "and the new one has its saves, " .. k .. ", " .. where)
    end
  end
end) end

-- A load of both games still owed (a trade cut between its two saves: one Pokemon in both games) when all say yes: the two games of
-- two moments are not filed as one save, and the load is still owed if they do not get there
function T.a_load_still_owed_is_neither_filed_nor_forgotten_on_the_way_back() brief(function()
  for _, gets in ipairs({ true, false }) do
    local disks, p, new, w = parted("fresh")
    local owed = w.c[1].cp.idx.pairs[new].auto[1].id
    local can, still = { w.c[1]._cp_can_load, w.c[2]._cp_can_load }, w.c[1]._cp_still
    w.c[1]._cp_can_load = function() return false end -- still on the trade's screen
    w.c[1]._cp_still = w.c[1]._cp_can_load
    w.c[1].cp_hold = { id = owed, label = "x" }
    F.set_var(w.env[1], VAR, 9) -- its side of the trade is of another moment
    assert(w.c[1]:cp_back(p))
    w.frames(30)
    if not gets then w.c[2]._cp_can_load = function() return false end end
    local was = { ids(entry(disks[1], new)), ids(entry(disks[2], new)) }
    assert(w.c[2]:cp_who(true))
    w.frames(30)
    w.c[1]._cp_can_load, w.c[1]._cp_still = can[1], still
    w.frames(gets and Coop.CP_GIFT_QUIET + 300 or Coop.WB_CALM + 900)
    for k = 1, 2 do assert(ids(entry(disks[k], new)) == was[k], "two moments are not one save, " .. k .. ": " .. ids(entry(disks[k], new))) end
    if gets then
      for k = 1, 2 do assert(w.c[k].cp_pair == p and var_of(w, k) == 0, "they are back, " .. k) end
      assert(w.c[1].cp_hold == nil, "and nothing is owed there")
    else
      assert(w.c[1].cp_pair == new and w.c[1].pp.turn == nil, "they stay")
      w.c[2]._cp_can_load = can[2]
      w.frames(Coop.CP_BUSY_RETRY + 300)
      assert(var_of(w, 1) == 0 and var_of(w, 2) == 0, "and the owed load comes: one moment in both")
    end
  end
end) end

-- All said yes at the title, the other game cannot load yet, and both go on into their games meanwhile: when the load is asked for again
-- the game they are in is not filed among the older saves
function T.the_game_they_leave_is_never_filed_in_the_older_pair() brief(function()
  local disks, p, new, w = parted("fresh")
  local was = { ids(entry(disks[1], p)), ids(entry(disks[2], p)) }
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  local can, playing = w.c[2]._cp_can_load, w.c[1]._wb_playing
  w.c[2]._cp_can_load = function() return false end
  w.c[1]._wb_playing = function() return false, false end
  assert(w.c[2]:cp_who(true))
  w.frames(60)
  assert(w.c[1].cp_pair == p and w.c[1].pp.turn, "in the older pair, the load asked for again in a moment")
  w.c[1]._wb_playing = playing
  w.frames(300)
  w.c[2]._cp_can_load = can
  w.frames(Coop.CP_GIFT_QUIET + 300)
  for k = 1, 2 do
    assert(ids(entry(disks[k], p)) == was[k], "the older saves are the ones they were, " .. k .. ": " .. ids(entry(disks[k], p)))
    assert(w.c[k].cp_pair == p and var_of(w, k) == 0, "and the two are back, " .. k)
  end
  assert(new ~= p)
end) end

-- An answer says which question it answers (saves.who.q): one about another question is ignored, and the one asked stays open. An app
-- from before the number sends none, and answers the one open
function T.an_answer_to_another_question_is_ignored() brief(function()
  local disks, p, new, w = parted("fresh")
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  local q = w.c[2]:saves_view().who.q
  assert(math.type(q) == "integer", "the question has a number")
  assert(w.c[2]:cp_who(false))
  w.frames(30)
  assert(w.c[2]:cp_back(p)) -- the one that said No asks itself: the other is asked, and that is a new question there
  w.frames(30)
  local now = w.c[1]:saves_view().who
  assert(now, "asked")
  assert(w.c[1]:cp_who(true, now.q + 1) == false, "not this question")
  w.frames(30)
  assert(w.c[1]:saves_view().who and w.c[1]:saves_view().who.q == now.q and var_of(w, 1) == 7, "still asked, and nothing done")
  assert(w.c[1]:cp_who(true, now.q))
  w.frames(Coop.CP_GIFT_QUIET + 300)
  for k = 1, 2 do assert(w.c[k].cp_pair == p and var_of(w, k) == 0) end
end) end

-- The host tries its own file of the older save before it sends the load: one that does not load there is loaded by nobody
function T.an_older_save_the_host_cannot_load_is_loaded_by_nobody() brief(function()
  local disks, p, new, w = parted("fresh")
  for k = 1, 2 do
    local env = w.env[k]
    env.state_snapshot = function() -- as every app has (coop_main.lua)
      local snap = {}
      for a, v in pairs(env.mem.bytes) do if a < 0x08000000 then snap[a] = v end end
      return snap
    end
    env.state_restore = function(snap)
      for a in pairs(env.mem.bytes) do if a < 0x08000000 then env.mem.bytes[a] = nil end end
      for a, v in pairs(snap) do env.mem.bytes[a] = v end
      return true
    end
  end
  for _, id in ipairs(w.c[1].cp:ids(p)) do disks[1].files["cp/" .. id .. ".ss"] = "cut short" end
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  assert(w.c[2]:cp_who(true))
  w.frames(Coop.CP_GIFT_QUIET + 300)
  for _, msg in ipairs(w.sent) do assert(msg.t ~= "kn", "no load was sent") end
  for k = 1, 2 do assert(w.c[k].cp_pair == new and var_of(w, k) == 7, "both stay in the game they were in, " .. k) end
end) end

-- What the host alone says, said by the third player to another guest: nobody's question opens and nothing is loaded
function T.a_guest_of_three_cannot_speak_for_the_host()
  local disks, p, new, w = parted("fresh", nil, 3)
  local was = print_of(disks[2], p)
  local q = ("ab"):rep(32)
  w.c[3]:send({ t = "kr", s = "ask", p = p, q = q, to = 1 })
  w.frames(5)
  assert(w.c[2].pp.back == nil and w.c[2].cp_pair == new, "no question of another guest's")
  w.c[3]:send({ t = "kn", id = w.c[2].cp:ids(new)[1], to = 1 })
  w.c[3]:send({ t = "kp", p = p, ids = {}, to = 1 })
  w.frames(30)
  assert(w.c[2].cp_pair == new and var_of(w, 2) == 7, "and no load or pair of its")
  assert(print_of(disks[2], p) == was)
end

-- A joint save made in the game while the question is open is the newest there is: it is no save "left on purpose" after a No
function T.a_save_made_while_the_question_is_open_counts() brief(function()
  local _, p, new, w = parted("fresh")
  w.c[1].cp:set_back(new, 40)
  assert(w.c[1]:cp_back(p))
  w.frames(30)
  assert(w.c[1].cp_pair == nil, "parked")
  w.c[1]:_set_n(30)
  w.c[1]:_saved(30)
  assert(w.c[2]:cp_who(false))
  w.frames(30)
  assert(w.c[1].cp:top(new) >= 30 and not w.c[1].cp.idx.pairs[new].back, "it counts for the pair they are still in")
end) end

return T
