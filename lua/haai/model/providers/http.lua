--- HTTP provider: talks to any OpenAI-compatible chat-completions
--- endpoint through a transport (see haai.model.transports.http, curl
--- based). Implements the provider interface documented in haai.model.
local prompt_module = require("haai.model.prompt")

local M = {}

M.__index = M

function M.new(opts)
  local self = setmetatable({}, M)

  self.model = opts.model
  self.temperature = opts.temperature or 0.2
  self.max_tokens = opts.max_tokens

  self.transport = opts.transport
  self.max_context_chars = opts.max_context_chars

  return self
end

local function extract(response)
  if type(response) ~= "table" then
    return nil, "Provider returned an invalid response"
  end

  if response.error then
    if type(response.error) == "table" then
      return nil, response.error.message or "Provider error"
    end

    return nil, tostring(response.error)
  end

  local content =
    response.choices
    and response.choices[1]
    and response.choices[1].message
    and response.choices[1].message.content

  if not content then
    return nil, "Provider returned no response content"
  end

  return content, nil
end

function M:ask(prompt, context, system_prompt, handlers)
  local messages = {}

  if system_prompt and system_prompt ~= "" then
    table.insert(messages, {
      role = "system",
      content = system_prompt,
    })
  end

  table.insert(messages, {
    role = "user",
    content = prompt_module.user_content(prompt, context, self.max_context_chars),
  })

  local body = {
    model = self.model,

    messages = messages,

    temperature = self.temperature,
  }

  if self.max_tokens then
    body.max_tokens = self.max_tokens
  end

  if handlers then
    return self.transport:request_async(body, function(response, err)
      if err then
        if handlers.on_done then
          handlers.on_done(err)
        end

        return
      end

      local content, content_err = extract(response)

      if content and handlers.on_chunk then
        handlers.on_chunk(content)
      end

      if handlers.on_done then
        handlers.on_done(content_err)
      end
    end)
  end

  local response, err = self.transport:request(body)

  if not response then
    return nil, err
  end

  return extract(response)
end

return M
