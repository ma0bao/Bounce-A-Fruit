--!strict
-- TestEZ-style spec. Run with a TestEZ runner once one is set up.

return function()
	local Config = require(script.Parent.Parent.Config)
	local RunLogic = require(script.Parent.RunLogic)

	describe("slamHeight", function()
		it("grows with charge", function()
			expect(RunLogic.slamHeight(0.5, 0) > RunLogic.slamHeight(0.1, 0)).to.equal(true)
		end)

		it("still bounces on an instant tap", function()
			expect(RunLogic.slamHeight(0, 0) > 0).to.equal(true)
		end)

		it("rewards the red zone", function()
			local justBelow = RunLogic.slamHeight(Config.RED_ZONE - 0.01, 0)
			expect(RunLogic.slamHeight(Config.RED_ZONE, 0) > justBelow * 1.1).to.equal(true)
		end)

		it("reaches about 8 studs for the starter build", function()
			expect(RunLogic.slamHeight(Config.RED_ZONE - 0.001, 0) <= 8).to.equal(true)
		end)
	end)

	describe("bounceHeight", function()
		it("never exceeds the cap", function()
			expect(RunLogic.bounceHeight(100, true, true)).to.equal(Config.MAX_BOUNCE_HEIGHT)
		end)
	end)

	describe("bounceJuice", function()
		it("scales with combo, crit and golden fruit", function()
			local base = RunLogic.bounceJuice(8, 0, false, false)
			expect(base).to.equal(8 * Config.FRUIT_VALUE)
			expect(RunLogic.bounceJuice(8, 5, false, false) > base).to.equal(true)
			expect(RunLogic.bounceJuice(8, 0, true, false)).to.equal(base * Config.CRIT_MULTIPLIER)
			expect(RunLogic.bounceJuice(8, 0, false, true)).to.equal(
				base * Config.GOLDEN_MULTIPLIER
			)
		end)

		it("caps the combo multiplier at x3", function()
			expect(RunLogic.comboMultiplier(Config.COMBO_CAP + 50)).to.equal(3)
		end)
	end)

	describe("classifyTap", function()
		local flight = 1
		local sweet = 0.07

		it("calls a landing-time tap perfect", function()
			expect(RunLogic.classifyTap(flight, flight, sweet, 0)).to.equal("perfect")
		end)

		it("calls a slightly early tap good", function()
			expect(RunLogic.classifyTap(flight - Config.EARLY_WINDOW + 0.01, flight, sweet, 0)).to.equal(
				"good"
			)
		end)

		it("rejects taps outside the window", function()
			expect(RunLogic.classifyTap(flight / 2, flight, sweet, 0)).to.equal("early")
			expect(RunLogic.classifyTap(flight + Config.LATE_WINDOW + 0.01, flight, sweet, 0)).to.equal(
				"late"
			)
		end)
	end)

	describe("sweetSpot", function()
		it("shrinks as legs pop", function()
			expect(RunLogic.sweetSpot(0, 3, 4) < RunLogic.sweetSpot(0, 4, 4)).to.equal(true)
		end)
	end)

	describe("popChance", function()
		it("never pops on a crit landing", function()
			expect(RunLogic.popChance("missed", true, true, 0)).to.equal(0)
		end)

		it("is riskier when overloaded and safer with grip", function()
			expect(
				RunLogic.popChance("good", true, false, 0)
					> RunLogic.popChance("good", false, false, 0)
			).to.equal(true)
			expect(
				RunLogic.popChance("missed", false, false, 5)
					< RunLogic.popChance("missed", false, false, 0)
			).to.equal(true)
		end)

		it("stays within 0 and 1", function()
			local chance = RunLogic.popChance("missed", true, false, 0)
			expect(chance >= 0 and chance <= 1).to.equal(true)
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
