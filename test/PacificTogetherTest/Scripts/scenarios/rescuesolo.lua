-- Rescue menu without a guest (2026-12-27): the menu opens and closes while playing alone. Driven through the console
-- (ptrescue), the same handlers as F9 and the number keys. Run: tools/run-test.ps1 -Scenario rescuesolo -Fixture garage -Headless
-- Mutation norescue: the menu never opens and solo_menu_shown FAILS.
return function(T)
    local steps = {}
    local function add(s) steps[#steps + 1] = s end
    local function addList(list) for _, s in ipairs(list) do add(s) end end
    local function cardVisible()
        for _, t in ipairs(FindAllOf("TextBlock") or {}) do
            if t:IsValid() and t:GetFName():ToString() == "PTCardTitle" then
                local frame = FindFirstOf("Border")
                for _, b in ipairs(FindAllOf("Border") or {}) do if b:IsValid() and b:GetFName():ToString() == "PTCardFrame" then frame = b end end
                return frame:GetVisibility() == 3 and t:GetText():ToString() == "RESCUE"
            end
        end
        return false
    end
    local function cardCollapsed()
        for _, b in ipairs(FindAllOf("Border") or {}) do
            if b:IsValid() and b:GetFName():ToString() == "PTCardFrame" then return b:GetVisibility() == 1 end
        end
        return false
    end
    addList(T.loadFixture("garage"))
    add({ check = "solo_no_guest", timeout = 30, cond = function() return T.pcs() == 1 and T.netMode() == "listen" end })
    add({ wait = 3 })
    add({ run = function() T.console("ptrescue menu") end })
    add({ check = "solo_menu_shown", timeout = 5, cond = cardVisible })
    add({ run = function() T.console("ptrescue menu") end })
    add({ check = "solo_menu_closed", timeout = 5, cond = cardCollapsed })
    add({ wait = 2 })
    return steps
end
