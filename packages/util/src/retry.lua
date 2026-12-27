--- When to ask a server again.
const retry = {}

--- A server which has a bad moment still has it a moment later, so each wait is longer.
const WAITS = { 1000, 3000, 9000 }

---@param failures integer # How often it has failed until now.
---@param status integer? # nil if there was no answer: without a network, more patience does not help.
---@return integer? milliseconds # nil if it is of no use.
function retry.getWait(failures, status)
	if not status then return failures == 1 and WAITS[1] or nil end
	const isTemporary = status >= 500 or status == 429 or status == 408
	return isTemporary and WAITS[failures] or nil
end

return retry
