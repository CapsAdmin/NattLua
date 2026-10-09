local dir = "test/tests/nattlua/analyzer/file_importing/import_data/"

-- the data of a file is the text of it, it is only code if it is a file of code
analyze(
	[[
    local type data = import_data("~/]] .. dir .. [[text.txt")
    attest.equal(data, "hello {{{ this is not lua\n")
]]
)

-- a file that is not there is an error, it does not stop the analysis because of what is missing
analyze(
	[[
    local type data = import_data("~/]] .. dir .. [[missing.lua")
]],
	"error importing file"
)
