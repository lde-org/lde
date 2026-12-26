--- How the user is asked whether a build may do something. The program that has a terminal sets this. It is here, and
--- not in `build.permission`, as most commands never load that.
---@class lde.consent
---@field isTrustingAll boolean # For machines where nobody is.
---@field getAsker fun(): (fun(question: lde.build.Question): lde.build.Answer)? # nil if there is nobody to ask.
return { isTrustingAll = os.getenv("LDE_TRUST") == "1", getAsker = || -> nil } --[[@as lde.consent]]
