return function(filter, logging, profiling, profiling_mode)
	require("test.environment")
	_G.begin_tests(logging, profiling, profiling_mode)
	local tests = _G.find_tests(filter)
	_G.set_test_paths(tests)
	local process_tests = _G.start_process_tests(tests, profiling)
	local ok, err = pcall(function()
		for _, test in ipairs(tests) do
			_G.run_single_test(test)
			_G.pump_process_tests(process_tests)
		end
	end)

	if not ok then
		_G.kill_process_tests(process_tests)
		error(err, 0)
	end

	_G.finish_process_tests(process_tests)
	_G.end_tests()
end
