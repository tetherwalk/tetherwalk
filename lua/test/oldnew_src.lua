-- SPDX-License-Identifier: GPL-3.0-or-later

-- The Lua of a published version (0.1.0-alpha.1, 0.1.0-alpha.2 or 0.1.0-alpha.4), loaded from git at test time into a module space of
-- its own, so that it runs in the same Lua as the current tree (test/oldnew_test.lua, test/reunite_old_test.lua). Nothing of it is
-- copied into the repository.
--
-- The revisions are tried in order: the commit that version was built from (full history), then the release tag of the public
-- repository, whose lua/ folder is that commit's export. A shallow clone or a source archive has neither.
local S = {}

S.REVS = { alpha1 = { "c468cbf0", "v0.1.0-alpha.1" }, alpha2 = { "ddc63c3b", "v0.1.0-alpha.2" },
  alpha4 = { "c4d132606", "v0.1.0-alpha.4" } }

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local repo = here .. "/../.."
local VIRTUAL = "oldnew:/lua/" -- where the old modules believe their folder is (lib/build.lua hashes its own bundle)

local function show(rev, path)
  local null = package.config:sub(1, 1) == "\\" and "NUL" or "/dev/null"
  local p = io.popen(string.format('git -C "%s" show %s:%s 2>%s', repo, rev, path, null), "r")
  if not p then return nil end
  local s = p:read("a")
  local ok = p:close()
  return ok and s or nil
end

-- A module space of its own over the old files: its require, package and io.open see the old lua/ folder only.
local function space(rev)
  local files, loaded = {}, {}
  local function source(rel)
    if files[rel] == nil then files[rel] = show(rev, "lua/" .. rel) or false end
    return files[rel] or nil
  end
  local env = setmetatable({}, { __index = _G })
  local function chunk(rel)
    local text = source(rel)
    if not text then return nil end
    return assert(load(text, "@" .. VIRTUAL .. rel, "t", env))
  end
  env._G = env
  env.package = { loaded = loaded, path = VIRTUAL .. "?.lua", config = package.config, searchers = {},
    searchpath = function(name)
      local rel = name:gsub("%.", "/") .. ".lua"
      if source(rel) then return VIRTUAL .. rel end
      return nil, "not in " .. rev
    end }
  env.require = function(name)
    if loaded[name] == nil then
      local f = chunk((name:gsub("%.", "/")) .. ".lua")
      if not f then error("module '" .. name .. "' is not in " .. rev, 2) end
      local v = f(name)
      if loaded[name] == nil then loaded[name] = v == nil and true or v end
    end
    return loaded[name]
  end
  env.loadfile = function(path)
    local rel = path:sub(1, #VIRTUAL) == VIRTUAL and path:sub(#VIRTUAL + 1)
    if not rel then return nil, "outside the old tree: " .. path end
    return chunk(rel)
  end
  env.io = setmetatable({ open = function(path, mode)
    if path:sub(1, #VIRTUAL) ~= VIRTUAL then return io.open(path, mode) end
    local text = source(path:sub(#VIRTUAL + 1))
    if not text then return nil, "not in " .. rev end
    return { read = function() return text end, close = function() return true end }
  end }, { __index = io })
  return env.require
end

--- The `require` of a published version ("alpha1", "alpha2", "alpha4"), or nil and why it cannot be had here.
function S.load(which)
  local revs = S.REVS[which]
  for _, rev in ipairs(revs) do
    if show(rev, "lua/test/fake.lua") then return space(rev), rev end
  end
  return nil, "none of " .. table.concat(revs, ", ") .. " can be read with git here (a shallow clone, a source archive or no git)"
end

return S
