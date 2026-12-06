--!strict
-- Server entry point.
local Services = script.Parent:WaitForChild("Services")
local BoardService = require(Services:WaitForChild("BoardService"))
local RoundService = require(Services:WaitForChild("RoundService"))

BoardService.init()
task.spawn(RoundService.start)
