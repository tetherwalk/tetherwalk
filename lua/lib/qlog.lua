-- SPDX-License-Identifier: GPL-3.0-or-later

-- FireRed and LeafGreen's Quest Log recap ("Previously on your quest...", played on CONTINUE): one answer, for every module, to
-- "is this game replaying it". During the recap each scene copies the flags and vars it recorded into SaveBlock1
-- (QL_CopySaveState), and the end (QuestLog_StartFinalScene) loads the real save back (LoadGameSave) before the state goes from
-- PLAYBACK_LAST to 0. What the game holds in those flags and vars is the recap's, never the player's story: nothing derived from
-- them may be sent to the partner, and a write that arrives meanwhile is lost at the reload, so it waits.
local M = {}

M.PLAYBACK = { [2] = true, [3] = true } -- gQuestLogState QL_STATE_PLAYBACK and _PLAYBACK_LAST (pret pokefirered quest_log.h)

--- True while the game replays the quest log recap.
---@param addr table the data's address table (`gQuestLogState` is nil on Emerald, where there is no recap)
---@param mem table memory reader with read8
---@return boolean
function M.replaying(addr, mem)
  return addr.gQuestLogState ~= nil and M.PLAYBACK[mem.read8(addr.gQuestLogState)] == true
end

return M
