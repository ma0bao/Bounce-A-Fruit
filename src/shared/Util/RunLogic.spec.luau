--!strict
-- TestEZ-style spec. Run with a TestEZ runner once one is set up.

return function()
	local Config = require(script.Parent.Parent.Config)
	local RunLogic = require(script.Parent.RunLogic)

	describe("payout", function()
		it("pays nothing without forks", function()
			expect(RunLogic.payout(10, 0, 0, false)).to.equal(0)
		end)

		it("multiplies bounces, forks and fork value", function()
			expect(RunLogic.payout(10, 4, 1, false)).to.equal(
				10 * 4 * Config.FORK_MATERIALS[2].value
			)
		end)

		it("applies the golden multiplier", function()
			expect(RunLogic.payout(2, 2, 0, true)).to.equal(4 * Config.GOLDEN_MULTIPLIER)
		end)
	end)

	describe("bouncePoints", function()
		it("pays more for perfects, combos and crits", function()
			local normal = RunLogic.bouncePoints(false, 0, false)
			expect(RunLogic.bouncePoints(true, 0, false) > normal).to.equal(true)
			expect(RunLogic.bouncePoints(true, 5, false) > RunLogic.bouncePoints(true, 0, false)).to.equal(
				true
			)
			expect(RunLogic.bouncePoints(false, 0, true)).to.equal(normal * Config.CRIT_MULTIPLIER)
		end)

		it("caps the combo multiplier", function()
			expect(RunLogic.comboMultiplier(Config.COMBO_CAP + 50)).to.equal(
				RunLogic.comboMultiplier(Config.COMBO_CAP)
			)
		end)
	end)

	describe("flightTime", function()
		it("gets shorter as forks are added", function()
			expect(RunLogic.flightTime(0, 10) < RunLogic.flightTime(0, 0)).to.equal(true)
		end)

		it("gets longer with springiness", function()
			expect(RunLogic.flightTime(5, 0) > RunLogic.flightTime(0, 0)).to.equal(true)
		end)
	end)

	describe("classifyTap", function()
		local flight = 1

		it("calls a landing-time tap perfect", function()
			expect(RunLogic.classifyTap(flight, flight, 0)).to.equal("perfect")
		end)

		it("calls a slightly early tap good", function()
			expect(RunLogic.classifyTap(flight - Config.EARLY_WINDOW + 0.01, flight, 0)).to.equal(
				"good"
			)
		end)

		it("rejects taps outside the window", function()
			expect(RunLogic.classifyTap(flight / 2, flight, 0)).to.equal("early")
			expect(RunLogic.classifyTap(flight + Config.LATE_WINDOW + 0.01, flight, 0)).to.equal(
				"late"
			)
		end)
	end)

	describe("upgradeCost", function()
		it("returns nil at max level and for unknown ids", function()
			expect(RunLogic.upgradeCost("ForkMaterial", Config.UPGRADES.ForkMaterial.maxLevel)).to.equal(
				nil
			)
			expect(RunLogic.upgradeCost("NotAnUpgrade", 0)).to.equal(nil)
		end)
	end)

	describe("quiverSize", function()
		it("never exceeds the visual fork cap", function()
			for level = 0, Config.UPGRADES.Quiver.maxLevel do
				expect(RunLogic.quiverSize(level) <= Config.MAX_VISUAL_FORKS).to.equal(true)
			end
		end)
	end)
end
