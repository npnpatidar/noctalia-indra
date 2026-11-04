--!nonstrict
-- Screen-to-text bar widget backed by indra-ocr.
--
-- Left click captures the screen into the plugin's data directory, runs
-- indra-ocr with --format text, and copies the result to the clipboard.
-- Everything except the initial render happens asynchronously, so the shell
-- stays responsive during the several seconds a full-screen OCR can take.

local ocr = require("./lib/indra.luau")

local function config(key, fallback)
  local value = noctalia.getConfig(key)
  if value == nil then
    return fallback
  end
  return value
end

local function resolveCommand(value, fallback)
  local command = value
  if type(command) ~= "string" or command == "" then
    command = fallback
  end
  if command:sub(1, 1) == "~" then
    command = noctalia.expandPath(command)
  end
  return command
end

local indraCommand = resolveCommand(config("indra_ocr_path", "indra-ocr"), "indra-ocr")
local grimCommand = resolveCommand(config("grim_path", "grim"), "grim")
local captureMode = config("capture_mode", "all")
local wantMath = config("math", false) == true
local keepFurniture = config("keep_furniture", false) == true
local notifyEnabled = config("notify", true) ~= false
local excludeBar = config("exclude_bar", true) ~= false
local barNameSetting = config("bar_name", "")
if type(barNameSetting) ~= "string" then
  barNameSetting = ""
end
local idleGlyph = config("glyph", "text-recognition")
if type(idleGlyph) ~= "string" or idleGlyph == "" then
  idleGlyph = "text-recognition"
end

local busy = false
local state = "idle" -- idle | busy | success | error
local detail = ""
local resetAt = 0

local function commandAvailable(command)
  if command:find("/", 1, true) ~= nil then
    return noctalia.fileExists(command)
  end
  return noctalia.commandExists(command)
end

local function resolveBar()
  local name = barNameSetting
  if name == "" then
    name = noctalia.getSetting("bar.order[0]") or "main"
  end
  local bar = noctalia.getSetting("bar." .. name)
  if type(bar) ~= "table" and barNameSetting ~= "" then
    name = noctalia.getSetting("bar.order[0]") or "main"
    bar = noctalia.getSetting("bar." .. name)
  end
  if type(bar) ~= "table" then
    return {
      name = name,
      position = "top",
      thickness = 34,
      marginEdge = 2,
    }
  end
  return {
    name = name,
    position = bar.position or "top",
    thickness = tonumber(bar.thickness) or 34,
    marginEdge = tonumber(bar.margin_edge) or 2,
  }
end

local missingCommand = nil
if not commandAvailable(grimCommand) then
  missingCommand = "grim"
elseif not commandAvailable(indraCommand) then
  missingCommand = "indra-ocr"
end

local function render()
  if state == "busy" then
    barWidget.setGlyph("loader")
    barWidget.setText("OCR")
    barWidget.setTooltip(noctalia.tr("tooltip.busy"))
    barWidget.setGlyphColor("primary")
  elseif state == "success" then
    barWidget.setGlyph("check")
    barWidget.setText("OCR")
    barWidget.setTooltip(detail)
    barWidget.setGlyphColor("primary")
  elseif state == "error" then
    barWidget.setGlyph("alert-triangle")
    barWidget.setText("OCR")
    barWidget.setTooltip(detail)
    barWidget.setGlyphColor("on_surface")
  else
    barWidget.setGlyph(idleGlyph)
    barWidget.setText("")
    if missingCommand ~= nil then
      barWidget.setTooltip(noctalia.tr("tooltip.missing", { command = missingCommand }))
    else
      barWidget.setTooltip(noctalia.tr("tooltip.idle"))
    end
    barWidget.setGlyphColor("on_surface")
  end
end

local function setState(nextState, message)
  state = nextState
  detail = message or ""
  if nextState == "success" then
    resetAt = noctalia.nowMs() + 5000
  elseif nextState == "error" then
    resetAt = noctalia.nowMs() + 10000
  else
    resetAt = 0
  end
  render()
end

local function failureReason(result)
  if result == nil then
    return "unknown error"
  end
  if result.timedOut then
    return noctalia.tr("error.timed_out")
  end
  local stderr = ocr.firstLine(result.stderr)
  if stderr ~= "" then
    return stderr
  end
  return string.format("exit code %d", result.exitCode or -1)
end

local function run(sourcePath)
  if busy then
    return
  end

  if sourcePath ~= nil and sourcePath:sub(1, 1) == "~" then
    sourcePath = noctalia.expandPath(sourcePath)
  end

  busy = true
  local started = noctalia.nowMs()
  local ownsFile = sourcePath == nil
  local imagePath = sourcePath

  local function cleanup()
    if ownsFile and imagePath ~= nil then
      noctalia.removeFile(imagePath)
    end
  end

  local function fail(message)
    cleanup()
    busy = false
    setState("error", message)
    if notifyEnabled then
      noctalia.notifyError(noctalia.tr("notify.failed.title"), message)
    end
  end

  local onOcr

  local function startOcr()
    local args = ocr.buildOcrArgs(indraCommand, imagePath, {
      math = wantMath,
      keepFurniture = keepFurniture,
    })
    local accepted = noctalia.runAsync(args, onOcr, ocr.OCR_TIMEOUT_MS)
    if not accepted then
      fail(noctalia.tr("error.ocr_start"))
    end
  end

  local function onCapture(result)
    if result.timedOut then
      fail(noctalia.tr("error.capture_timeout"))
    elseif (result.exitCode or 0) ~= 0 then
      fail(noctalia.tr("error.capture_failed", { reason = failureReason(result) }))
    elseif not noctalia.fileExists(imagePath) then
      fail(noctalia.tr("error.no_screenshot"))
    else
      startOcr()
    end
  end

  onOcr = function(result)
    if result.timedOut then
      fail(noctalia.tr("error.ocr_timeout"))
    elseif (result.exitCode or 0) ~= 0 then
      fail(noctalia.tr("error.ocr_failed", { reason = failureReason(result) }))
    else
      local text = ocr.cleanText(result.stdout)
      if text == "" then
        fail(noctalia.tr("error.empty_text"))
      elseif not noctalia.copyToClipboard(text, "text/plain") then
        fail(noctalia.tr("error.clipboard"))
      else
        cleanup()
        busy = false
        local count = ocr.charCount(text)
        local seconds = math.max(0, (noctalia.nowMs() - started) / 1000)
        setState("success", noctalia.tr("tooltip.success", {
          count = tostring(count),
          seconds = string.format("%.1f", seconds),
        }))
        if result.stdoutTruncated then
          noctalia.log("indra-ocr output was truncated at Noctalia's 1 MiB subprocess limit")
        end
        if notifyEnabled then
          noctalia.notify(noctalia.tr("notify.done.title"), noctalia.tr("notify.done.body", {
            count = tostring(count),
          }))
        end
      end
    end
  end

  setState("busy", noctalia.tr("tooltip.busy"))

  if imagePath ~= nil then
    if not noctalia.fileExists(imagePath) then
      fail(noctalia.tr("error.no_source"))
      return
    end
    startOcr()
    return
  end

  local dataDir = noctalia.pluginDataDir()
  if dataDir == nil then
    fail(noctalia.tr("error.no_data_dir"))
    return
  end

  imagePath = dataDir .. "/screen-" .. tostring(noctalia.nowMs()) .. ".png"
  local focusedName = noctalia.focusedOutputName()
  local region = nil
  if excludeBar then
    local bar = resolveBar()
    local strip = ocr.barStripLogicalPixels(bar.thickness, bar.marginEdge, 2)
    region = ocr.captureRegion(noctalia.outputs(), captureMode, focusedName, bar.position, strip)
  end
  local args = ocr.buildCaptureArgs(grimCommand, captureMode, focusedName, imagePath, region)
  local accepted = noctalia.runAsync(args, onCapture, ocr.CAPTURE_TIMEOUT_MS)
  if not accepted then
    fail(noctalia.tr("error.capture_start"))
  end
end

render()

function update()
  noctalia.setUpdateInterval(1000)
  if resetAt > 0 and noctalia.nowMs() >= resetAt then
    resetAt = 0
    if not busy then
      setState("idle")
    end
  end
end

function onClick()
  run(nil)
end

-- Manual trigger and test hook:
--   noctalia msg plugin naresh/indra-ocr:ocr focused run
--   noctalia msg plugin naresh/indra-ocr:ocr focused run /path/to/image.png
-- With a path, the screenshot step is skipped and that file is OCR'd.
function onIpc(event, payload)
  if event == "run" or event == "ocr" then
    local path = nil
    if type(payload) == "string" and payload ~= "" then
      path = payload
    end
    run(path)
  end
end
