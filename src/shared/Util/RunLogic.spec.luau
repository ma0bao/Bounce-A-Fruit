--!strict
-- TestEZ-style spec. Run with a TestEZ runner once one is set up.

return function()
	local Config = require(script.Parent.Parent.Config)
	local RunLogic = require(script.Parent.RunLogic)

	local apple = RunLogic.fruitStats(nil)

	local function freshState()
		return { hop = 0, height = Config.IDLE_HOP_HEIGHT, mega = false, combo = 0, sugar = 0 }
	end

	describe("nextHop", function()
		it("idle-hops and pays nothing without a tap", function()
			local state = freshState()
			local outcome = RunLogic.nextHop(state, nil, 1, 0, 0, apple, false)
			expect(outcome.kind).to.equal("idle")
			expect(outcome.juice).to.equal(0)
			expect(state.height).to.equal(Config.IDLE_HOP_HEIGHT)
		end)

		it("BOINGs and pays on any tap", function()
			local outcome = RunLogic.nextHop(freshState(), false, 1, 0, 0, apple, false)
			expect(outcome.kind).to.equal("boing")
			expect(outcome.juice > 0).to.equal(true)
		end)

		it("pays a Perfect more than a Good", function()
			local good = RunLogic.nextHop(freshState(), false, 1, 0, 0, apple, false)
			local perfect = RunLogic.nextHop(freshState(), true, 1, 0, 0, apple, false)
			if good.super == perfect.super then
				expect(perfect.juice > good.juice).to.equal(true)
			end
		end)

		it("builds a combo on Perfects and resets it otherwise", function()
			local state = freshState()
			RunLogic.nextHop(state, true, 1, 0, 0, apple, false)
			RunLogic.nextHop(state, true, 1, 0, 0, apple, false)
			expect(state.combo).to.equal(2)
			RunLogic.nextHop(state, false, 1, 0, 0, apple, false)
			expect(state.combo).to.equal(0)
		end)

		it("fires a Mega Bounce when Sugar Rush fills", function()
			local state = freshState()
			local perfectsNeeded = math.ceil(1 / Config.SUGAR_PER_PERFECT - 1e-6)
			local outcome
			for _ = 1, perfectsNeeded do
				outcome = RunLogic.nextHop(state, true, 1, 0, 0, apple, false)
			end
			expect(outcome.mega).to.equal(true)
			expect(state.sugar).to.equal(0)
		end)

		it("gives the same Super BOINGs on both sides for the same seed", function()
			local a, b = freshState(), freshState()
			for _ = 1, 50 do
				local x = RunLogic.nextHop(a, false, 42, 0, 5, apple, false)
				local y = RunLogic.nextHop(b, false, 42, 0, 5, apple, false)
				expect(x.super).to.equal(y.super)
				expect(x.height).to.equal(y.height)
			end
		end)
	end)

	describe("isPerfectTap", function()
		it("accepts taps just before landing and during the squash", function()
			expect(RunLogic.isPerfectTap(-0.05, 0.14, 0)).to.equal(true)
			expect(RunLogic.isPerfectTap(Config.DWELL, 0.14, 0)).to.equal(true)
		end)

		it("calls early taps Good", function()
			expect(RunLogic.isPerfectTap(-0.5, 0.14, 0)).to.equal(false)
		end)
	end)

	describe("heights", function()
		it("never exceed the cap", function()
			expect(RunLogic.boingHeight(1, apple, true, true) <= Config.MAX_BOUNCE_HEIGHT).to.equal(
				true
			)
		end)

		it("float longer on a Mega Bounce", function()
			expect(RunLogic.flightTime(10, true) > RunLogic.flightTime(10, false)).to.equal(true)
		end)
	end)

	describe("comboMultiplier", function()
		it("caps at x3", function()
			expect(RunLogic.comboMultiplier(Config.COMBO_CAP + 50)).to.equal(3)
		end)
	end)

	describe("upgradeCost", function()
		it("returns nil at max level and for unknown ids", function()
			expect(RunLogic.upgradeCost("Sockets", Config.UPGRADES.Sockets.maxLevel)).to.equal(nil)
			expect(RunLogic.upgradeCost("NotAnUpgrade", 0)).to.equal(nil)
		end)

		it("matches each upgrade's max level to its table", function()
			expect(Config.UPGRADES.Sockets.maxLevel + 1).to.equal(#Config.SOCKET_COUNTS)
			expect(Config.UPGRADES.LegMaterial.maxLevel + 1).to.equal(#Config.LEG_MATERIALS)
		end)
	end)
end
