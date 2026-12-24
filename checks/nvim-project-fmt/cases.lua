-- Each case edits a.txt, which starts as `x=1`, and names what must be on disk
-- once Neovim has exited. `file` is checked by a second Neovim, so quitting is
-- tested too. The stub formatter turns `x=1` into `x = 1` after half a second.
local cases = {}

local function wait(ms)
	vim.wait(ms, function()
		return false
	end)
end
local function type_line(text)
	vim.api.nvim_buf_set_lines(0, -1, -1, false, { text })
end
local function check(ok, message)
	if not ok then
		vim.fn.writefile({ message }, "failure")
	end
end

cases.save = {
	run = function()
		vim.cmd("write")
		check(vim.fn.readfile("a.txt")[1] == "x=1", "the save waited for the formatter")
		wait(1500)
		check(not vim.bo.modified, "buffer left modified")
	end,
	want = { "x = 1" },
}

cases.edit_during_format = {
	run = function()
		vim.cmd("write")
		type_line("y=2")
		wait(1500)
		check(vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "x=1", "stale result applied")
	end,
	want = { "x=1" },
}

-- The queued second run must not write what was typed after the second save.
cases.edit_after_two_saves = {
	run = function()
		vim.cmd("write")
		wait(100)
		type_line("y=2")
		vim.cmd("write")
		type_line("z=3")
		wait(2500)
		check(vim.bo.modified, "unsaved edit was written")
	end,
	want = { "x=1", "y=2" },
}

cases.save_twice = {
	run = function()
		vim.cmd("write")
		wait(100)
		type_line("y=2")
		vim.cmd("write")
		wait(2500)
	end,
	want = { "x = 1", "y = 2" },
}

cases.write_copy = {
	run = function()
		type_line("y=2")
		vim.cmd("write copy.txt")
		wait(1500)
		check(vim.bo.modified, "writing a copy saved the original")
	end,
	want = { "x=1" },
}

cases.manual_does_not_write = {
	run = function()
		LazyVim.format.run(0)
		wait(1500)
		check(vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "x = 1", "buffer not formatted")
	end,
	want = { "x=1" },
}

cases.manual_then_save = {
	run = function()
		LazyVim.format.run(0)
		wait(100)
		vim.cmd("write")
		wait(2500)
		check(not vim.bo.modified, "buffer left modified")
	end,
	want = { "x = 1" },
}

cases.close_after_save = {
	run = function()
		vim.cmd("write")
		vim.cmd("bdelete")
		wait(2500)
	end,
	want = { "x = 1" },
}

cases.quit_after_save = {
	run = function()
		vim.cmd("wq")
	end,
	want = { "x = 1" },
}

cases.symlinked = {
	run = function()
		vim.uv.fs_symlink(vim.fn.getcwd(), "../link")
		vim.cmd("edit ../link/a.txt")
		vim.cmd("write")
		wait(1500)
	end,
	want = { "x = 1" },
}

-- Declined, a project is not asked about again until a manual format, and
-- nothing else formats its files.
cases.untrusted = {
	answer = 1, -- ignore
	run = function()
		vim.cmd("write")
		vim.cmd("write")
		wait(1500)
		check(Asked == 1, "asked " .. Asked .. " times, expected once")
		LazyVim.format.run(0)
		wait(1500)
		check(Asked == 2, "a manual format did not ask again")
		check(vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "x=1", "untrusted formatter ran")
	end,
	want = { "x=1" },
}

cases.trusted_when_asked = {
	answer = 4, -- allow
	run = function()
		vim.cmd("write")
		wait(1500)
		type_line("y=2")
		vim.cmd("write")
		wait(1500)
		check(Asked == 1, "asked " .. Asked .. " times, expected once")
	end,
	want = { "x = 1", "y = 2" },
}

cases.no_project = {
	run = function()
		vim.fn.delete("treefmt.toml")
		vim.cmd("write")
		wait(1500)
	end,
	want = { "x=1" },
}

local case = cases[vim.env.CASE]
if vim.env.VERIFY then
	local got = vim.fn.readfile("a.txt")
	local failure = vim.fn.filereadable("failure") == 1 and vim.fn.readfile("failure")[1]
	if vim.fn.filereadable("ran") == 0 then
		failure = "the case did not run"
	elseif not vim.deep_equal(got, case.want) then
		failure = "a.txt is " .. vim.inspect(got) .. ", expected " .. vim.inspect(case.want)
	end
	if failure then
		io.stderr:write(failure .. "\n")
		vim.cmd("cquit 1")
	end
	vim.cmd("qall!")
end

vim.opt.runtimepath:prepend(vim.env.CONFORM)
vim.opt.runtimepath:prepend(vim.env.CONFIG)
vim.o.hidden = true
local registered
LazyVim = {
	format = {
		register = function(formatter)
			registered = formatter
		end,
		run = function(buf)
			buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
			if #registered.sources(buf) > 0 then
				registered.format(buf)
			end
		end,
	},
}
vim.api.nvim_create_autocmd("BufWritePre", {
	callback = function(args)
		LazyVim.format.run(args.buf)
	end,
})
require("conform").setup({ formatters = require("plugins.conform_spec").opts.formatters })
require("project_fmt").setup()

-- Neovim's trust prompt. A case without an answer is in a trusted project.
Asked = 0
vim.fn.confirm = function()
	Asked = Asked + 1
	return case.answer or 1
end
if not case.answer then
	assert(vim.secure.trust({ action = "allow", path = vim.fn.getcwd() }))
end

vim.schedule(function()
	vim.fn.writefile({}, "ran")
	local ok, err = pcall(case.run)
	check(ok, tostring(err))
	vim.cmd("qall!")
end)
