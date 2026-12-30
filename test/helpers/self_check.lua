-- analyzes a program from its entry points with one analyzer, like the self-check does
return function(config, cli, entry_points, on_compiler, analyzer_overrides)
	config = cli.copy_and_deep_merge(config, config.entry_point_config or {})
	local Compiler = require("nattlua.compiler")
	local environment = require("nattlua.analyzer.base.environment")
	local analyzer_config = {}

	for k, v in pairs(config.analyzer or {}) do
		analyzer_config[k] = v
	end

	for k, v in pairs(analyzer_overrides or {}) do
		analyzer_config[k] = v
	end

	analyzer_config.working_directory = "./"
	local analyzer = require("nattlua.analyzer.analyzer").New(analyzer_config)

	for _, entry_point in ipairs(entry_points) do
		analyzer.parsed_paths[entry_point] = true

		-- an entry point that an earlier one requires is already analyzed, analyzing it again
		-- would only add another copy of its module
		if analyzer.required_by_path[entry_point:gsub("^%./", "")] then
			cli.print_success("Already analyzed through an earlier entry point: " .. entry_point)
			goto continue
		end

		cli.print_success("Analyzing from entry point: " .. entry_point)
		local compiler = Compiler.FromFile(entry_point, config)

		-- the entry points share the environment the first one built
		if analyzer.compiler then
			compiler:SetEnvironments(
				environment.GetDefaultEnvironment(analyzer, "runtime"),
				environment.GetDefaultEnvironment(analyzer, "typesystem")
			)
		end

		if on_compiler then on_compiler(compiler) end

		local ok, err = compiler:Analyze(analyzer)

		if not ok then
			cli.print_error("Analysis failed for entry point " .. entry_point .. ": " .. tostring(err))
		end

		::continue::
	end

	return analyzer, config
end
