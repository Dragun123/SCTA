---local TACreateInitialArmyGroup = CreateInitialArmyGroup

function CreateInitialArmyGroup(strArmy, createCommander)
    if not ScenarioInfo.WindStatsTA then
		ScenarioInfo.WindStatsTA = {Thread = ForkThread(WindTAThread)}
	end
	--[[for index, moddata in __active_mods do
		if moddata.name == 'All factions FAF BlackOps Nomads' then
			TACreateInitialArmyGroup(strArmy, createCommander)
		end
	end]] ---Need To Decide How I want compatibility to work
	local tblGroup = CreateArmyGroup(strArmy, 'INITIAL')
	local cdrUnit = false
	local initialUnitName
    if createCommander and ( tblGroup == nil or 0 == table.getn(tblGroup) )  then
		local ABrain = GetArmyBrain(strArmy);
		local faction = import('/lua/factions.lua').Factions[ABrain:GetFactionIndex()]
		if ABrain.BrainType == 'Human' and faction and (faction.Key == 'arm' or faction.Key == 'core') then
			---ARM or CORE picked in the lobby: that commander, no faction selector
			cdrUnit = CreateInitialArmyUnit(strArmy, faction.InitialUnit)
			if ScenarioInfo.Options['PrebuiltUnits'] == 'Off' then
				cdrUnit:HideBone(0, true)
				ForkThread(CommanderWarpDelay, cdrUnit, 3, ABrain)
			end
		--[[elseif(ABrain.BrainType == 'Human') then
			local initialUnitName = 'mas0001'
			cdrUnit = CreateInitialArmyUnit(strArmy, initialUnitName)
			cdrUnit:SetUnSelectable(false)
			cdrUnit:SetBusy(true)
			cdrUnit:SetBlockCommandQueue(true)
			ForkThread(ControlDelay, cdrUnit, 8.75)]]
		else
			local tblGroup = CreateArmyGroup( strArmy, 'INITIAL')
			local cdrUnit = false
		
			if createCommander and ( tblGroup == nil or 0 == table.getn(tblGroup) ) then
				local per = ScenarioInfo.ArmySetup[ABrain.Name].AIPersonality
				if string.find(per, 'scta') or string.find(per, 'm28ta') then
                    if string.find(per, 'arm') then
					initialUnitName = 'armcom'
                    ABrain.TA = 'ARM'
				    elseif string.find(per, 'core') then
					initialUnitName = 'corcom'
                    ABrain.TA = 'CORE'
                    else
                    local coinFlip = math.random(2)
                        if coinFlip == 1 then
                            initialUnitName = 'armcom'
                            ABrain.TA = 'ARM'
                            else
                            initialUnitName = 'corcom'
                            ABrain.TA = 'CORE'
                        end
                    end
                    if string.find(per, 'm28ta') and not __blueprints['mai2806'] then
                        ForkThread(M28Warning)
                    end
				else
					local factionIndex = GetArmyBrain(strArmy):GetFactionIndex()
					initialUnitName = import('/lua/factions.lua').Factions[factionIndex].InitialUnit
				end
				cdrUnit = CreateInitialArmyUnit(strArmy, initialUnitName)
				if EntityCategoryContains(categories.COMMAND, cdrUnit) then
					if ScenarioInfo.Options['PrebuiltUnits'] == 'Off' then
						cdrUnit:HideBone(0, true)
						ForkThread(CommanderWarpDelay, cdrUnit, 3, ABrain)
					end
				end
			end
		end
    end
    return tblGroup, cdrUnit
end


function ControlDelay(cdrUnit, delay)
    WaitSeconds(delay)
		cdrUnit:SetUnSelectable(false)
		cdrUnit:SetBusy(false)
		cdrUnit:SetBlockCommandQueue(false)
end

function WindTAThread()
	WaitTicks(26)
	--Declared locally for performance, since they are used a lot.
	local random = math.random
	local min = math.min
	local max = math.max
	local mod = math.mod
	while true do
		ScenarioInfo.WindStatsTA.Power = min(max( (ScenarioInfo.WindStatsTA.Power or 0.5) + 0.5 - random(),0),1)
		--Defines a real number, starting from 0.5, between 0 and 1 that randomly fluctuates by up to 0.5 either direction.
		--math.random() with no args returns a real number between 0 and 1
		WaitTicks(30 + 1)
		--Wait ticks waits 1 less tick than it should. #timingissues
	end
end

function M28Warning()
    if not ScenarioInfo.M28Warning then
    ScenarioInfo.M28Warning = true
    WaitTicks(50)
    PrintText('M28 Mod not enabled, M28 TA AI will not work', 20, 'ff0000', 5, 'center')
    --LOG('IEXIST')
    end
end