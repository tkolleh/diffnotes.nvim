-- diffnotes.nvim — file, line, and range notes for DiffBandit in Neovim.
if vim.g.loaded_diffnotes then
  return
end
vim.g.loaded_diffnotes = true

local commands = require("diffnotes.commands")

vim.api.nvim_create_user_command("DiffNotes", function(args)
  local sub = args.fargs[1]
  local range = (args.range and args.range > 0) and { first = args.line1, last = args.line2 } or nil
  if sub == nil or sub == "open" then
    commands.open()
  elseif sub == "add" then
    commands.add(range)
  elseif sub == "file" then
    commands.file()
  elseif sub == "diagnostics" then
    commands.diagnostics()
  elseif sub == "clear" then
    commands.clear()
  elseif sub == "list" then
    commands.list()
  elseif sub == "export" then
    commands.export()
  elseif sub == "close" then
    commands.close()
  elseif sub == "commit" then
    if not args.fargs[2] then
      vim.notify("diffnotes: commit requires a revision", vim.log.levels.ERROR)
    else
      commands.commit(args.fargs[2])
    end
  elseif sub == "range" then
    if not args.fargs[2] or not args.fargs[3] then
      vim.notify("diffnotes: range requires BASE and TIP", vim.log.levels.ERROR)
    else
      commands.range(args.fargs[2], args.fargs[3])
    end
  elseif sub == "merge-base" then
    if not args.fargs[2] then
      vim.notify("diffnotes: merge-base requires BASE", vim.log.levels.ERROR)
    else
      commands.merge_base(args.fargs[2], args.fargs[3] or "HEAD")
    end
  else
    vim.notify("diffnotes: unknown subcommand: " .. tostring(sub), vim.log.levels.ERROR)
  end
end, {
  nargs = "*",
  range = true,
  desc = "DiffNotes: file, line, and range notes for DiffBandit",
})
