local M = {}

M.__index = M

function M.new(opts)
  local self = setmetatable({}, M)

  self.endpoint = opts.endpoint
  self.api_key = opts.api_key

  return self
end

local function build_args(self, body)
  local args = {
    "curl",
    "-sS",
    "-X",
    "POST",
    self.endpoint,
    "-H",
    "Content-Type: application/json",
    "-d",
    vim.json.encode(body),
  }

  if self.api_key then
    table.insert(args, "-H")
    table.insert(args, "Authorization: Bearer " .. self.api_key)
  end

  return args
end

local function decode(result)
  if result.code ~= 0 then
    return nil, result.stderr
  end

  local ok, response = pcall(vim.json.decode, result.stdout)

  if not ok then
    return nil, "Invalid JSON response: " .. tostring(result.stdout)
  end

  return response, nil
end

function M:request(body)
  local result = vim.system(build_args(self, body), {
    text = true,
  }):wait()

  return decode(result)
end

function M:request_async(body, callback)
  local job = vim.system(build_args(self, body), {
    text = true,
  }, function(result)
    callback(decode(result))
  end)

  return {
    cancel = function()
      pcall(function()
        job:kill(15)
      end)
    end,
  }
end

return M
