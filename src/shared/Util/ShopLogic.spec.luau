--!strict
-- TestEZ-style spec. Run with a TestEZ runner once one is set up.

return function()
	local Fruits = require(script.Parent.Parent.Fruits)
	local ShopLogic = require(script.Parent.ShopLogic)

	local function state(overrides: { [string]: any }?): ShopLogic.FruitState
		local base: { [string]: any } = {
			equippedFruit = Fruits.STARTER,
			ownedFruits = {},
			ripeness = {},
			fruitBounces = {},
		}
		for key, value in overrides or {} do
			base[key] = value
		end
		return base :: any
	end

	describe("catalog", function()
		it("has 12 fruits with unique ids, starting free with the Apple", function()
			expect(#Fruits.LIST).to.equal(12)
			local seen = {}
			for _, fruit in Fruits.LIST do
				expect(seen[fruit.id]).to.equal(nil)
				seen[fruit.id] = true
				expect(#fruit.id <= 32).to.equal(true)
			end
			expect(Fruits.LIST[1].id).to.equal(Fruits.STARTER)
			expect(Fruits.LIST[1].cost).to.equal(0)
		end)

		it("gets pricier and juicier down the list", function()
			for index = 2, #Fruits.LIST do
				expect(Fruits.LIST[index].cost > Fruits.LIST[index - 1].cost).to.equal(true)
				expect(Fruits.LIST[index].value > Fruits.LIST[index - 1].value).to.equal(true)
			end
		end)
	end)

	describe("owning and equipping", function()
		it("always owns the starter", function()
			expect(ShopLogic.owns(state(), Fruits.STARTER)).to.equal(true)
		end)

		it("falls back to the starter when the equipped fruit is not owned", function()
			local stats = ShopLogic.fruitStats(state({ equippedFruit = "Starfruit" }))
			expect(stats.id).to.equal(Fruits.STARTER)
		end)

		it("can't buy the starter or an unknown fruit", function()
			expect(ShopLogic.fruitCost(Fruits.STARTER)).to.equal(nil)
			expect(ShopLogic.fruitCost("Banana")).to.equal(nil)
		end)

		it("points at the cheapest fruit not owned yet", function()
			local nextFruit = ShopLogic.nextFruit(state({ ownedFruits = { Pear = true } }))
			expect(nextFruit and nextFruit.id).to.equal("Orange")
		end)
	end)

	describe("ripeness", function()
		it("costs more each level and stops at the max", function()
			local a = ShopLogic.ripenessCost("Apple", 0) :: number
			local b = ShopLogic.ripenessCost("Apple", 1) :: number
			expect(b > a).to.equal(true)
			expect(ShopLogic.ripenessCost("Apple", Fruits.MAX_RIPENESS)).to.equal(nil)
			expect(ShopLogic.ripenessCost("Banana", 0)).to.equal(nil)
		end)

		it("multiplies Juice", function()
			local plain = ShopLogic.fruitStats(state()).value
			local ripe = ShopLogic.fruitStats(state({ ripeness = { Apple = 10 } })).value
			expect(ripe).to.equal(plain * 2)
		end)
	end)

	describe("mastery", function()
		it("steps through Shiny, Golden and Rainbow", function()
			expect((ShopLogic.mastery(999))).to.equal("None")
			expect((ShopLogic.mastery(1000))).to.equal("Shiny")
			expect((ShopLogic.mastery(10000))).to.equal("Golden")
			local name, _, nextGoal = ShopLogic.mastery(100000)
			expect(name).to.equal("Rainbow")
			expect(nextGoal).to.equal(nil)
		end)
	end)
end
