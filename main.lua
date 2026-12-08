require "import"
import "android.app.*"
import "android.os.*"
import "android.widget.*"
import "android.view.*"
import "android.content.*"
import "android.media.*"
import "android.net.*"
import "android.provider.*"
import "android.graphics.*"
import "android.speech.tts.*"
import "android.text.*"
import "android.util.*"
import "java.io.*"
import "java.net.*"
import "java.lang.*"
import "java.util.*"
import "org.json.*"

-- Android 14 StrictMode Safety
pcall(function()
  StrictMode.setVmPolicy(StrictMode.VmPolicy.Builder().build())
end)

-- App Version & GitHub Auto-Update URLs
local CURRENT_VERSION = "1.1"
local VERSION_URL = "https://raw.githubusercontent.com/blindpowerhub-hash/ibrahim-ansari/main/version.txt"
local UPDATE_CODE_URL = "https://raw.githubusercontent.com/blindpowerhub-hash/ibrahim-ansari/main/main.lua"
local RELEASE_NOTE_URL = "https://raw.githubusercontent.com/blindpowerhub-hash/ibrahim-ansari/main/note.txt"

-- Resolve Actual Script File Path (Works even when loaded from encrypted wrapper)
local PLUGIN_PATH = (function()
  local p = ""
  pcall(function()
    if activity and activity.getLuaPath then
      p = tostring(activity.getLuaPath() or "")
    end
  end)
  if p == "" or p == "nil" then
    local src = debug.getinfo(1, "S").source
    p = src and src:match("^@?(.*)$") or ""
  end
  return p
end)()

local updateInProgress = false

-- Firebase & Admin Configuration
local FIREBASE_DB_URL = "https://ibrahim-6e4a3-default-rtdb.firebaseio.com"
local ADMIN_PIN = "332211"
local SOUND_SEND_PATH = "/storage/emulated/0/解说/Tools/Unique Voice to Audio/btp/send.mp3"
local SOUND_RECEIVE_PATH = "/storage/emulated/0/解说/Tools/Unique Voice to Audio/btp/receive.mp3"

-- Built-in API Keys (Primary + Backup Auto-Fallback)
local API_KEYS_POOL = {
  "sk_car_GiPh8YJ9gXf6ryfQYzbtWP",
  "sk_car_jEWDLe8NqXHJK2WovNCSr1"
}

local prefs = activity.getSharedPreferences("BTPVoiceStudioPrefs", Context.MODE_PRIVATE)
local custom_api_key = prefs.getString("custom_api_key", "")
local registered_user_name = tostring(prefs.getString("registered_user_name", "")):gsub("^%s*(.-)%s*$", "%1")
local last_seen_notif_id = prefs.getString("last_seen_notif_id", "")

-- Track installed version so update dialog never repeats after updating
local effective_current_version = CURRENT_VERSION
pcall(function()
  local savedVer = prefs.getString("installed_app_version", "")
  if savedVer ~= "" and tonumber(savedVer) and tonumber(CURRENT_VERSION) then
    if tonumber(savedVer) > tonumber(CURRENT_VERSION) then
      effective_current_version = savedVer
    end
  end
end)

-- Unique Device User ID
local device_user_id = prefs.getString("device_user_id", "")
if device_user_id == "" then
  local androidId = ""
  pcall(function()
    androidId = tostring(Settings.Secure.getString(activity.getContentResolver(), Settings.Secure.ANDROID_ID))
  end)
  if androidId == "" or androidId == "nil" then
    androidId = "user_" .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999))
  end
  device_user_id = "u_" .. androidId:gsub("[^%w_]", "")
  prefs.edit().putString("device_user_id", device_user_id).apply()
end

-- Strict Check for Verified Developer Status
local function isVerifiedDeveloperName(nameStr)
  local clean = string.lower(tostring(nameStr or "")):gsub("^%s*(.-)%s*$", "%1")
  if clean == "" then return false end
  return (clean == "ibrahim ansari" or clean == "bhanu pratap")
end

-- Internal Cache & Persistent Library Paths
local cacheDir = tostring(activity.getCacheDir().getAbsolutePath())
local filesDir = tostring(activity.getFilesDir().getAbsolutePath())
local libraryDir = File(filesDir .. "/BTP_Voice_Library")
if not libraryDir.exists() then libraryDir.mkdirs() end

local current_active_audio_path = cacheDir .. "/btp_voice_temp.mp3"
local is_audio_ready = false
local mediaPlayer = MediaPlayer()
local sfxPlayer = MediaPlayer()
local activePlayerBtn = nil
local mediaRecorder = nil
local is_recording_voice = false
local recording_seconds = 0
local recordTimerHandler = Handler(Looper.getMainLooper())
local current_record_path = cacheDir .. "/chat_voice_note.3gp"

-- Play Sound Effect (send.mp3 / receive.mp3) Safely
local function playChatSoundEffect(soundPath)
  pcall(function()
    local f = File(soundPath)
    if f.exists() and f.length() > 0 then
      if sfxPlayer.isPlaying() then sfxPlayer.stop() end
      sfxPlayer.reset()
      local fis = FileInputStream(f)
      sfxPlayer.setDataSource(fis.getFD())
      fis.close()
      sfxPlayer.prepare()
      sfxPlayer.start()
    else
      local notifUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
      local r = RingtoneManager.getRingtone(activity, notifUri)
      if r then r.play() end
    end
  end)
end

-- Offline Android TTS for Status & Notification Announcements
local statusTts = nil
pcall(function()
  statusTts = TextToSpeech(activity, TextToSpeech.OnInitListener{
    onInit = function(status)
      if status == TextToSpeech.SUCCESS then
        statusTts.setLanguage(Locale.US)
      end
    end
  })
end)

local function speakStatusCue(msg)
  pcall(function()
    if statusTts then
      statusTts.speak(msg, TextToSpeech.QUEUE_FLUSH, nil, "btp_cue")
    end
  end)
end

-- Base Voices List
local voices = {
  {name = "Rohan - Steady Communicator (Default)", id = "4877b818-c7fe-4c89-b1cf-eadf8e23da72"},
  {name = "Zara - Customer Guide", id = "01fc5e31-71e9-40dc-a220-06dbd4b4ed7e"},
  {name = "Riva - Service Coordinator", id = "a631bc8b-ea1c-49bb-8dab-7a118afd11b8"},
  {name = "Siya - Bright Conversationalist", id = "4459a9a5-69d6-4680-b970-e13dc51845b6"},
  {name = "Anuj - Engaging Narrator", id = "db6b0ed5-d5d3-463d-ae85-518a07d3c2b4"},
  {name = "Dev - Friendly Host", id = "6b02ffe5-e3cb-48c0-a023-c72f85953375"},
  {name = "Sneha - Empathetic Voice", id = "910fb75e-1d20-4840-ac63-ac6b26a71bdc"},
  {name = "Linnea - Courteous Attendant", id = "5f21130c-c643-4e44-8d24-e0a63f32e4e2"},
  {name = "Daniel - Modern Assistant", id = "47c38ca4-5f35-497b-b1a3-415245fb35e1"},
  {name = "Gemma - Decisive Agent", id = "a81fccdc-5595-4dfc-ae76-4de6a515b8a2"}
}

-- Load cached official voices if previously fetched
pcall(function()
  local savedJson = prefs.getString("cached_official_voices", "")
  if savedJson ~= "" then
    local arr = JSONArray(savedJson)
    if arr.length() > 0 then
      voices = {}
      for i = 0, arr.length() - 1 do
        local obj = arr.getJSONObject(i)
        table.insert(voices, {
          name = tostring(obj.getString("name")),
          id = tostring(obj.getString("id"))
        })
      end
    end
  end
end)

-- Language Options
local languages = {
  {name = "Auto Detect (Hindi / English / Urdu)", code = "auto"},
  {name = "Hindi (India)", code = "hi"},
  {name = "English (India / Global)", code = "en"},
  {name = "Urdu", code = "ur"},
  {name = "Bengali", code = "bn"},
  {name = "Tamil", code = "ta"},
  {name = "Telugu", code = "te"},
  {name = "Marathi", code = "mr"}
}

-- 13 Emotions with Cartesia SSML / Controls
local emotions = {
  {name = "Neutral (Default)", ssmlEmotion = nil, speedRatio = 1.0},
  {name = "Happy / Joyful", ssmlEmotion = "happy", speedRatio = 1.05},
  {name = "Excited / Energetic", ssmlEmotion = "excited", speedRatio = 1.15},
  {name = "Sad / Melancholic", ssmlEmotion = "sad", speedRatio = 0.88},
  {name = "Angry / Intense", ssmlEmotion = "angry", speedRatio = 1.1},
  {name = "Calm / Soothing", ssmlEmotion = "calm", speedRatio = 0.9},
  {name = "Curious / Questioning", ssmlEmotion = "curious", speedRatio = 1.0},
  {name = "Empathetic / Caring", ssmlEmotion = "sympathetic", speedRatio = 0.92},
  {name = "Confident / Bold", ssmlEmotion = "confident", speedRatio = 1.02},
  {name = "Surprised / Amazed", ssmlEmotion = "surprised", speedRatio = 1.1},
  {name = "Serious / Formal", ssmlEmotion = "serious", speedRatio = 0.95},
  {name = "Friendly / Warm", ssmlEmotion = "content", speedRatio = 1.0},
  {name = "Soft / Gentle", ssmlEmotion = "tender", speedRatio = 0.85}
}

-- Automatic Language Detection
local function detectTextLanguage(text)
  for i = 1, #text - 2 do
    local b1, b2 = text:byte(i), text:byte(i + 1)
    if b1 == 0xE0 and (b2 == 0xA4 or b2 == 0xA5) then
      return "hi"
    elseif b1 >= 0xD8 and b1 <= 0xDB then
      return "ur"
    end
  end
  local lower = " " .. string.lower(text) .. " "
  local indicMarkers = {
    " kya ", " hai ", " hain ", " kaise ", " kaisa ", " aap ", " tum ", " main ", " mera ",
    " meri ", " hum ", " hamara ", " nahi ", " nahin ", " haan ", " accha ", " achha ",
    " bhai ", " dost ", " namaste ", " salam ", " shukriya ", " dhanyavad ", " kahan ",
    " kab ", " kyun ", " kyunki ", " lekin ", " aur ", " par ", " ko ", " ka ", " ki ", " ke "
  }
  for _, word in ipairs(indicMarkers) do
    if lower:find(word, 1, true) then
      return "hi"
    end
  end
  return "en"
end

local function escapeJson(str)
  str = tostring(str or "")
  str = str:gsub("\\", "\\\\")
  str = str:gsub('"', '\\"')
  str = str:gsub("\n", "\\n")
  str = str:gsub("\r", "\\r")
  str = str:gsub("\t", "\\t")
  return str
end

local function getActiveKeysList()
  local list = {}
  if custom_api_key ~= "" then
    table.insert(list, custom_api_key)
  end
  for _, k in ipairs(API_KEYS_POOL) do
    if k ~= custom_api_key then
      table.insert(list, k)
    end
  end
  return list
end

-- Simple HTTP GET Helper for GitHub Version, Note, and Update Code
local function httpGetText(urlStr)
  local body = nil
  local status = 0
  pcall(function()
    local urlObj = URL(urlStr)
    local conn = urlObj.openConnection()
    conn.setRequestMethod("GET")
    conn.setRequestProperty("Cache-Control", "no-cache")
    conn.setConnectTimeout(12000)
    conn.setReadTimeout(20000)
    status = conn.getResponseCode()
    if status == 200 then
      local reader = BufferedReader(InputStreamReader(conn.getInputStream(), "UTF-8"))
      local sb = StringBuilder()
      local line = reader.readLine()
      local first = true
      while line do
        if not first then sb.append("\n") end
        sb.append(line)
        first = false
        line = reader.readLine()
      end
      reader.close()
      body = tostring(sb.toString())
    end
    conn.disconnect()
  end)
  return status, body
end

-- Firebase REST Helper (GET / PUT / POST / PATCH) with Error Detail
local function firebaseRequest(method, path, jsonPayload)
  local resultStr = ""
  local success = false
  local errDetail = ""
  pcall(function()
    local fullUrl = FIREBASE_DB_URL .. path .. ".json"
    local urlObj = URL(fullUrl)
    local conn = urlObj.openConnection()
    if method == "PATCH" then
      conn.setRequestMethod("POST")
      conn.setRequestProperty("X-HTTP-Method-Override", "PATCH")
    else
      conn.setRequestMethod(method)
    end
    conn.setRequestProperty("Content-Type", "application/json; charset=UTF-8")
    conn.setConnectTimeout(15000)
    conn.setReadTimeout(25000)

    if jsonPayload and (method == "PUT" or method == "POST" or method == "PATCH") then
      conn.setDoOutput(true)
      local outS = conn.getOutputStream()
      outS.write(String(jsonPayload).getBytes("UTF-8"))
      outS.flush()
      outS.close()
    end

    local code = conn.getResponseCode()
    if code >= 200 and code < 300 then
      local reader = BufferedReader(InputStreamReader(conn.getInputStream(), "UTF-8"))
      local sb = StringBuilder()
      local line = reader.readLine()
      while line do
        sb.append(line)
        line = reader.readLine()
      end
      reader.close()
      resultStr = tostring(sb.toString())
      success = true
    else
      errDetail = "HTTP " .. tostring(code)
    end
    conn.disconnect()
  end)
  return success, resultStr, errDetail
end

-- Pure Lua + Java Safe Base64 Encoder (Guarantees 100% Encoding on Any Android / AndroLua+)
local b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local function encodeBytesLuaFallback(data)
  return ((data:gsub('.', function(x)
    local r, b = '', x:byte()
    for i = 8, 1, -1 do r = r .. (b % 2 ^ i - b % 2 ^ (i - 1) > 0 and '1' or '0') end
    return r
  end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
    if (#x < 6) then return '' end
    local c = 0
    for i = 1, 6 do c = c + (x:sub(i, i) == '1' and 2 ^ (6 - i) or 0) end
    return b64chars:sub(c + 1, c + 1)
  end) .. ({ '', '==', '=' })[#data % 3 + 1])
end

local function encodeFileToBase64(filePath)
  local encoded = ""
  -- Method 1: Java RandomAccessFile + android.util.Base64
  pcall(function()
    local f = File(filePath)
    if f.exists() and f.length() > 0 then
      local raf = RandomAccessFile(f, "r")
      local len = raf.length()
      local rawBytes = byte[len]
      raf.readFully(rawBytes)
      raf.close()
      encoded = tostring(Base64.encodeToString(rawBytes, Base64.NO_WRAP))
    end
  end)
  if encoded ~= "" and encoded ~= "nil" then
    return encoded
  end

  -- Method 2: Pure Lua Binary File Read + Base64 Fallback (Never fails if Java byte[] fails)
  pcall(function()
    local fh = io.open(filePath, "rb")
    if fh then
      local raw = fh:read("*a")
      fh:close()
      if raw and #raw > 0 then
        encoded = encodeBytesLuaFallback(raw)
      end
    end
  end)
  return encoded
end

local function decodeBase64ToFile(b64Str, outFilePath)
  local ok = false
  pcall(function()
    local cleanB64 = tostring(b64Str):gsub("%s+", "")
    local bytes = Base64.decode(cleanB64, Base64.DEFAULT)
    local fos = FileOutputStream(outFilePath)
    fos.write(bytes)
    fos.flush()
    fos.close()
    ok = true
  end)
  return ok
end

-- Save Copy Automatically to Internal Voice Library
local function addToInternalLibrary(sourcePath, prefixTag)
  local libFileName = prefixTag .. "_" .. os.date("%d%b_%H%M%S") .. ".mp3"
  local destFile = File(libraryDir, libFileName)
  pcall(function()
    local inS = FileInputStream(sourcePath)
    local outS = FileOutputStream(destFile)
    local buf = byte[4096]
    local len = inS.read(buf)
    while len ~= -1 do
      outS.write(buf, 0, len)
      len = inS.read(buf)
    end
    outS.flush()
    outS.close()
    inS.close()
  end)
  return destFile.getAbsolutePath()
end

-- Export Any File to Public Music/BTP_Voice_Studio
local function saveToPublicStorage(sourceFilePath, displayFileName)
  local savedPath = ""
  local ok, err = pcall(function()
    if Build.VERSION.SDK_INT >= 29 then
      local values = ContentValues()
      values.put(MediaStore.MediaColumns.DISPLAY_NAME, displayFileName .. ".mp3")
      values.put(MediaStore.MediaColumns.MIME_TYPE, "audio/mpeg")
      values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MUSIC .. "/BTP_Voice_Studio")

      local resolver = activity.getContentResolver()
      local collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
      local uri = resolver.insert(collection, values)

      if uri then
        local outS = resolver.openOutputStream(uri)
        local inS = FileInputStream(sourceFilePath)
        local buf = byte[4096]
        local len = inS.read(buf)
        while len ~= -1 do
          outS.write(buf, 0, len)
          len = inS.read(buf)
        end
        outS.flush()
        outS.close()
        inS.close()
        savedPath = "Music/BTP_Voice_Studio/" .. displayFileName .. ".mp3"
      end
    else
      local dir = File("/sdcard/Music/BTP_Voice_Studio/")
      if not dir.exists() then dir.mkdirs() end
      local destFile = File(dir, displayFileName .. ".mp3")
      savedPath = destFile.getAbsolutePath()

      local inS = FileInputStream(sourceFilePath)
      local outS = FileOutputStream(destFile)
      local buf = byte[4096]
      local len = inS.read(buf)
      while len ~= -1 do
        outS.write(buf, 0, len)
        len = inS.read(buf)
      end
      outS.flush()
      outS.close()
      inS.close()
      MediaScannerConnection.scanFile(activity, {savedPath}, {"audio/mpeg"}, nil)
    end
  end)
  return ok, savedPath, tostring(err)
end

-- Share Any Audio File
local function shareAudioFile(sourceFilePath, shareTitle)
  pcall(function()
    local values = ContentValues()
    values.put(MediaStore.MediaColumns.DISPLAY_NAME, shareTitle .. ".mp3")
    values.put(MediaStore.MediaColumns.MIME_TYPE, "audio/mpeg")
    if Build.VERSION.SDK_INT >= 29 then
      values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MUSIC .. "/.BTP_Temp")
    end

    local resolver = activity.getContentResolver()
    local collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    local shareUri = resolver.insert(collection, values)

    if shareUri then
      local outS = resolver.openOutputStream(shareUri)
      local inS = FileInputStream(sourceFilePath)
      local buf = byte[4096]
      local len = inS.read(buf)
      while len ~= -1 do
        outS.write(buf, 0, len)
        len = inS.read(buf)
      end
      outS.flush()
      outS.close()
      inS.close()

      local shareIntent = Intent(Intent.ACTION_SEND)
      shareIntent.setType("audio/mpeg")
      shareIntent.putExtra(Intent.EXTRA_STREAM, shareUri)
      shareIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)

      local chooser = Intent.createChooser(shareIntent, "Share " .. shareTitle)
      chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
      activity.startActivity(chooser)
    end
  end)
end

-- Core Cartesia TTS Request
local function requestCartesiaSpeech(textToSpeak, voiceId, langCode, emotionObj, outFilePath)
  local keys = getActiveKeysList()

  local resolvedLang = langCode
  if resolvedLang == "auto" then
    resolvedLang = detectTextLanguage(textToSpeak)
  end

  local styledTranscript = textToSpeak
  if emotionObj then
    local prefixTags = ""
    if emotionObj.ssmlEmotion then
      prefixTags = prefixTags .. string.format('<emotion value="%s"/>', emotionObj.ssmlEmotion)
    end
    if emotionObj.speedRatio and emotionObj.speedRatio ~= 1.0 then
      prefixTags = prefixTags .. string.format('<speed ratio="%.2f"/>', emotionObj.speedRatio)
    end
    if prefixTags ~= "" then
      styledTranscript = prefixTags .. " " .. textToSpeak
    end
  end

  local safeText = escapeJson(styledTranscript)

  local jsonBody = string.format([[{
    "model_id": "sonic-latest",
    "transcript": "%s",
    "voice": {
      "mode": "id",
      "id": "%s"
    },
    "output_format": {
      "container": "mp3",
      "encoding": "mp3",
      "sample_rate": 44100
    },
    "language": "%s"
  }]], safeText, voiceId, resolvedLang)

  local lastError = "Unknown error"

  for idx, apiKey in ipairs(keys) do
    local ok, err = pcall(function()
      local urlObj = URL("https://api.cartesia.ai/tts/bytes")
      local conn = urlObj.openConnection()
      conn.setRequestMethod("POST")
      conn.setRequestProperty("Authorization", "Bearer " .. apiKey)
      conn.setRequestProperty("Cartesia-Version", "2024-11-13")
      conn.setRequestProperty("Content-Type", "application/json; charset=UTF-8")
      conn.setConnectTimeout(15000)
      conn.setReadTimeout(30000)
      conn.setDoOutput(true)

      local outStream = conn.getOutputStream()
      outStream.write(String(jsonBody).getBytes("UTF-8"))
      outStream.flush()
      outStream.close()

      local code = conn.getResponseCode()
      if code == 200 then
        local inStream = conn.getInputStream()
        local fileOut = FileOutputStream(outFilePath)
        local buf = byte[4096]
        local len = inStream.read(buf)
        local total = 0
        while len ~= -1 do
          fileOut.write(buf, 0, len)
          total = total + len
          len = inStream.read(buf)
        end
        fileOut.flush()
        fileOut.close()
        inStream.close()
        conn.disconnect()

        if total > 100 then
          lastError = nil
        else
          lastError = "Empty audio returned"
        end
      else
        local errStream = conn.getErrorStream()
        local errMsg = ""
        if errStream then
          local reader = BufferedReader(InputStreamReader(errStream, "UTF-8"))
          local line = reader.readLine()
          while line do
            errMsg = errMsg .. line
            line = reader.readLine()
          end
          reader.close()
        end
        conn.disconnect()
        lastError = "HTTP " .. tostring(code) .. " " .. errMsg
      end
    end)

    if ok and lastError == nil then
      return true, resolvedLang, ""
    elseif not ok then
      lastError = tostring(err)
    end
  end

  return false, resolvedLang, lastError
end

-- Helper to Play Any Audio Path Safely
local function playAudioFile(filePath, toggleBtn, onFinishCallback)
  pcall(function()
    if mediaPlayer.isPlaying() then
      mediaPlayer.stop()
    end
    mediaPlayer.reset()
    local fis = FileInputStream(filePath)
    mediaPlayer.setDataSource(fis.getFD())
    fis.close()
    mediaPlayer.prepare()
    mediaPlayer.setOnCompletionListener(MediaPlayer.OnCompletionListener{
      onCompletion = function(mp)
        if toggleBtn then toggleBtn.setText("Play") end
        if onFinishCallback then onFinishCallback() end
      end
    })
    mediaPlayer.start()
    if toggleBtn then toggleBtn.setText("Pause") end
    activePlayerBtn = toggleBtn
  end)
end

-- ================= MAIN POPUP UI LAYOUT =================
local popupLayout = {
  LinearLayout,
  orientation = "vertical",
  layout_width = "fill",
  layout_height = "wrap",
  backgroundColor = "#141414",
  padding = "14dp",

  -- Top Header Bar (Always Fixed at Top)
  {
    LinearLayout,
    orientation = "horizontal",
    layout_width = "fill",
    gravity = "center_vertical",
    layout_marginBottom = "10dp",
    {
      TextView,
      id = "appMainTitle",
      text = "BTP Voice Studio",
      textSize = "17sp",
      textColor = "#FFFFFF",
      layout_width = "0dp",
      layout_weight = 1
    },
    {
      TextView,
      id = "headerDevLabel",
      text = "Developed by Ibrahim Ansari",
      textSize = "11sp",
      textColor = "#00E5FF",
      gravity = "right",
      layout_width = "wrap"
    },
    {
      Button,
      id = "btnClosePlayerTop",
      text = "Close Player",
      visibility = View.GONE,
      textSize = "12sp",
      textColor = "#FFFFFF",
      backgroundColor = "#D84315",
      layout_width = "wrap",
      layout_height = "34dp",
      paddingLeft = "10dp",
      paddingRight = "10dp"
    }
  },

  -- ================= SECTION 1: HOME MENU =================
  {
    ScrollView,
    id = "homeMenuSection",
    layout_width = "fill",
    layout_height = "wrap",
    {
      LinearLayout,
      orientation = "vertical",
      layout_width = "fill",

      {
        TextView,
        id = "homeUserBadgeText",
        text = "User: Not Registered",
        textSize = "12sp",
        textColor = "#FFD54F",
        layout_marginBottom = "8dp"
      },
      {
        Button,
        id = "btnOpenUniqueVoice",
        text = "Unique Voice to Audio",
        textSize = "15sp",
        textColor = "#000000",
        backgroundColor = "#00E5FF",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenPodcastMode",
        text = "Podcast Mode (Multi-Speaker)",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#7B1FA2",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenCustomIdMode",
        text = "Custom Voice ID Studio",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#00838F",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenVoiceLibrary",
        text = "Voice Library (Saved Audios)",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#2E7D32",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenDevMessage",
        text = "Direct Developer Message",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#1565C0",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenNotifications",
        text = "Notifications & Announcements",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#EF6C00",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "9dp"
      },
      {
        Button,
        id = "btnOpenSettings",
        text = "Settings & Official Voices",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#333333",
        layout_width = "fill",
        layout_height = "44dp",
        layout_marginBottom = "9dp"
      },
      -- Bottom Row: Credits + Exit Side-by-Side
      {
        LinearLayout,
        orientation = "horizontal",
        layout_width = "fill",
        weightSum = 2,
        {
          Button,
          id = "btnOpenCredits",
          text = "Credits",
          textSize = "15sp",
          textColor = "#FFD54F",
          backgroundColor = "#262626",
          layout_width = "0dp",
          layout_weight = 1,
          layout_height = "44dp",
          layout_marginRight = "5dp"
        },
        {
          Button,
          id = "btnExitBottom",
          text = "Exit",
          textSize = "15sp",
          textColor = "#FFFFFF",
          backgroundColor = "#B71C1C",
          layout_width = "0dp",
          layout_weight = 1,
          layout_height = "44dp",
          layout_marginLeft = "5dp"
        }
      }
    }
  },

  -- ================= SECTION 2: UNIQUE VOICE TO AUDIO =================
  {
    ScrollView,
    id = "ttsSection",
    visibility = View.GONE,
    layout_width = "fill",
    layout_height = "wrap",
    {
      LinearLayout,
      orientation = "vertical",
      layout_width = "fill",

      {
        EditText,
        id = "inputText",
        hint = "Enter text in Hindi, English, or Urdu...",
        hintTextColor = "#888888",
        textColor = "#FFFFFF",
        backgroundColor = "#222222",
        padding = "12dp",
        minLines = 3,
        maxLines = 5,
        gravity = "top|left",
        layout_width = "fill"
      },
      {
        TextView,
        id = "charCountText",
        text = "Characters: 0",
        textSize = "12sp",
        textColor = "#AAAAAA",
        gravity = "right",
        layout_width = "fill",
        layout_marginTop = "4dp",
        layout_marginBottom = "8dp"
      },
      {
        TextView,
        text = "Select Voice (or Play Original Voice Sample):",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "4dp"
      },
      {
        LinearLayout,
        orientation = "horizontal",
        layout_width = "fill",
        gravity = "center_vertical",
        layout_marginBottom = "8dp",
        {
          Spinner,
          id = "voiceSpinner",
          layout_width = "0dp",
          layout_weight = 1,
          layout_height = "44dp",
          backgroundColor = "#262626",
          layout_marginRight = "6dp"
        },
        {
          Button,
          id = "btnPlayVoiceSample",
          text = "Sample",
          textSize = "12sp",
          textColor = "#000000",
          backgroundColor = "#FFD54F",
          layout_width = "wrap_content",
          layout_height = "44dp",
          paddingLeft = "12dp",
          paddingRight = "12dp"
        }
      },
      {
        LinearLayout,
        orientation = "horizontal",
        layout_width = "fill",
        weightSum = 2,
        layout_marginBottom = "8dp",
        {
          Button,
          id = "btnSearchVoiceQuick",
          text = "Search Voice",
          textSize = "12sp",
          textColor = "#FFFFFF",
          backgroundColor = "#37474F",
          layout_width = "0dp",
          layout_weight = 1,
          layout_height = "38dp",
          layout_marginRight = "4dp"
        },
        {
          Button,
          id = "btnLoadOfficialQuick",
          text = "Load All Official Voices",
          textSize = "12sp",
          textColor = "#00E5FF",
          backgroundColor = "#263238",
          layout_width = "0dp",
          layout_weight = 1,
          layout_height = "38dp",
          layout_marginLeft = "4dp"
        }
      },
      {
        TextView,
        text = "Language (Auto Detect):",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "3dp"
      },
      {
        Spinner,
        id = "accentSpinner",
        layout_width = "fill",
        layout_height = "44dp",
        backgroundColor = "#262626",
        layout_marginBottom = "8dp"
      },
      {
        TextView,
        text = "Select Emotion & Speed (13 Styles):",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "3dp"
      },
      {
        Spinner,
        id = "emotionSpinner",
        layout_width = "fill",
        layout_height = "44dp",
        backgroundColor = "#262626",
        layout_marginBottom = "12dp"
      },
      {
        LinearLayout,
        id = "progressLayout",
        orientation = "horizontal",
        visibility = View.GONE,
        gravity = "center_vertical",
        layout_width = "fill",
        backgroundColor = "#202020",
        padding = "10dp",
        layout_marginBottom = "10dp",
        {
          ProgressBar,
          layout_width = "24dp",
          layout_height = "24dp",
          layout_marginRight = "10dp"
        },
        {
          TextView,
          id = "progressText",
          text = "Generating audio, please wait...",
          textColor = "#00E5FF",
          textSize = "13sp"
        }
      },
      {
        Button,
        id = "btnGenerate",
        text = "Generate Audio",
        textSize = "15sp",
        textColor = "#000000",
        backgroundColor = "#00E5FF",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "10dp"
      },
      {
        LinearLayout,
        id = "playerControlsLayout",
        orientation = "vertical",
        visibility = View.GONE,
        layout_width = "fill",
        backgroundColor = "#1F1F1F",
        padding = "10dp",
        layout_marginBottom = "10dp",
        {
          TextView,
          id = "statusText",
          text = "Generation successful! Saved to Library.",
          textColor = "#4CAF50",
          textSize = "13sp",
          gravity = "center",
          layout_width = "fill",
          layout_marginBottom = "8dp"
        },
        {
          LinearLayout,
          orientation = "horizontal",
          layout_width = "fill",
          weightSum = 3,
          {
            Button,
            id = "btnPlayPause",
            text = "Play",
            textColor = "#FFFFFF",
            backgroundColor = "#2E7D32",
            layout_width = "0dp",
            layout_weight = 1,
            layout_marginRight = "4dp"
          },
          {
            Button,
            id = "btnSave",
            text = "Download",
            textColor = "#FFFFFF",
            backgroundColor = "#1565C0",
            layout_width = "0dp",
            layout_weight = 1,
            layout_marginLeft = "4dp",
            layout_marginRight = "4dp"
          },
          {
            Button,
            id = "btnShare",
            text = "Share",
            textColor = "#FFFFFF",
            backgroundColor = "#6A1B9A",
            layout_width = "0dp",
            layout_weight = 1,
            layout_marginLeft = "4dp"
          }
        }
      },
      {
        Button,
        id = "btnBackFromTts",
        text = "Back",
        textSize = "14sp",
        textColor = "#FFFFFF",
        backgroundColor = "#424242",
        layout_width = "fill",
        layout_height = "44dp"
      }
    }
  },

  -- ================= SECTION 3: PODCAST MODE =================
  {
    LinearLayout,
    id = "podcastSection",
    orientation = "vertical",
    visibility = View.GONE,
    layout_width = "fill",

    {
      TextView,
      text = "Scroll speakers below. Generate button stays pinned at bottom:",
      textSize = "12sp",
      textColor = "#BBBBBB",
      layout_marginBottom = "6dp"
    },
    {
      ScrollView,
      id = "podcastSpeakersScroll",
      layout_width = "fill",
      layout_height = "230dp",
      backgroundColor = "#191919",
      padding = "6dp",
      layout_marginBottom = "8dp",
      {
        LinearLayout,
        id = "podcastSpeakersContainer",
        orientation = "vertical",
        layout_width = "fill"
      }
    },
    {
      Button,
      id = "btnAddPodcastSpeaker",
      text = "+ Add Speaker",
      textSize = "14sp",
      textColor = "#000000",
      backgroundColor = "#FFD54F",
      layout_width = "fill",
      layout_height = "40dp",
      layout_marginBottom = "6dp"
    },
    {
      TextView,
      id = "podcastStatusText",
      text = "Ready to create podcast.",
      textSize = "12sp",
      textColor = "#00E5FF",
      gravity = "center",
      layout_width = "fill",
      layout_marginBottom = "6dp"
    },
    {
      Button,
      id = "btnGeneratePodcast",
      text = "Generate & Merge Podcast",
      textSize = "15sp",
      textColor = "#FFFFFF",
      backgroundColor = "#7B1FA2",
      layout_width = "fill",
      layout_height = "46dp",
      layout_marginBottom = "8dp"
    },
    {
      LinearLayout,
      id = "podcastPlayerControls",
      orientation = "horizontal",
      visibility = View.GONE,
      layout_width = "fill",
      weightSum = 3,
      layout_marginBottom = "8dp",
      {
        Button,
        id = "btnPodcastPlayPause",
        text = "Play",
        textColor = "#FFFFFF",
        backgroundColor = "#2E7D32",
        layout_width = "0dp",
        layout_weight = 1,
        layout_marginRight = "4dp"
      },
      {
        Button,
        id = "btnPodcastSave",
        text = "Download",
        textColor = "#FFFFFF",
        backgroundColor = "#1565C0",
        layout_width = "0dp",
        layout_weight = 1,
        layout_marginLeft = "4dp",
        layout_marginRight = "4dp"
      },
      {
        Button,
        id = "btnPodcastShare",
        text = "Share",
        textColor = "#FFFFFF",
        backgroundColor = "#6A1B9A",
        layout_width = "0dp",
        layout_weight = 1,
        layout_marginLeft = "4dp"
      }
    },
    {
      Button,
      id = "btnBackFromPodcast",
      text = "Back",
      textColor = "#FFFFFF",
      backgroundColor = "#424242",
      layout_width = "fill",
      layout_height = "42dp"
    }
  },

  -- ================= SECTION 4: CUSTOM VOICE ID STUDIO =================
  {
    ScrollView,
    id = "customIdSection",
    visibility = View.GONE,
    layout_width = "fill",
    layout_height = "wrap",
    {
      LinearLayout,
      orientation = "vertical",
      layout_width = "fill",

      {
        TextView,
        text = "Paste Cartesia Voice ID:",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "4dp"
      },
      {
        EditText,
        id = "customVoiceIdInput",
        hint = "e.g. 4877b818-c7fe-4c89-b1cf-eadf8e23da72",
        hintTextColor = "#888888",
        textColor = "#00E5FF",
        backgroundColor = "#222222",
        padding = "12dp",
        singleLine = true,
        layout_width = "fill",
        layout_marginBottom = "10dp"
      },
      {
        TextView,
        text = "Enter Text to Speak:",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "4dp"
      },
      {
        EditText,
        id = "customIdTextInput",
        hint = "Type your script here...",
        hintTextColor = "#888888",
        textColor = "#FFFFFF",
        backgroundColor = "#222222",
        padding = "12dp",
        minLines = 3,
        maxLines = 6,
        gravity = "top|left",
        layout_width = "fill",
        layout_marginBottom = "10dp"
      },
      {
        TextView,
        text = "Select Emotion:",
        textSize = "13sp",
        textColor = "#CCCCCC",
        layout_marginBottom = "4dp"
      },
      {
        Spinner,
        id = "customIdEmotionSpinner",
        layout_width = "fill",
        layout_height = "44dp",
        backgroundColor = "#262626",
        layout_marginBottom = "12dp"
      },
      {
        Button,
        id = "btnGenerateCustomId",
        text = "Generate with Custom ID",
        textSize = "15sp",
        textColor = "#FFFFFF",
        backgroundColor = "#00838F",
        layout_width = "fill",
        layout_height = "46dp",
        layout_marginBottom = "10dp"
      },
      {
        LinearLayout,
        id = "customIdPlayerControls",
        orientation = "horizontal",
        visibility = View.GONE,
        layout_width = "fill",
        weightSum = 3,
        layout_marginBottom = "10dp",
        {
          Button,
          id = "btnCustomIdPlayPause",
          text = "Play",
          textColor = "#FFFFFF",
          backgroundColor = "#2E7D32",
          layout_width = "0dp",
          layout_weight = 1,
          layout_marginRight = "4dp"
        },
        {
          Button,
          id = "btnCustomIdSave",
          text = "Download",
          textColor = "#FFFFFF",
          backgroundColor = "#1565C0",
          layout_width = "0dp",
          layout_weight = 1,
          layout_marginLeft = "4dp",
          layout_marginRight = "4dp"
        },
        {
          Button,
          id = "btnCustomIdShare",
          text = "Share",
          textColor = "#FFFFFF",
          backgroundColor = "#6A1B9A",
          layout_width = "0dp",
          layout_weight = 1,
          layout_marginLeft = "4dp"
        }
      },
      {
        Button,
        id = "btnBackFromCustomId",
        text = "Back",
        textColor = "#FFFFFF",
        backgroundColor = "#424242",
        layout_width = "fill",
        layout_height = "44dp"
      }
    }
  },

  -- ================= SECTION 5: VOICE LIBRARY =================
  {
    ScrollView,
    id = "librarySection",
    visibility = View.GONE,
    layout_width = "fill",
    layout_height = "wrap",
    {
      LinearLayout,
      orientation = "vertical",
      layout_width = "fill",

      {
        TextView,
        id = "libraryInfoText",
        text = "All generated voices & podcasts are automatically stored here:",
        textSize = "12sp",
        textColor = "#BBBBBB",
        layout_marginBottom = "10dp"
      },
      {
        LinearLayout,
        id = "libraryItemsContainer",
        orientation = "vertical",
        layout_width = "fill",
        layout_marginBottom = "10dp"
      },
      {
        Button,
        id = "btnBackFromLibrary",
        text = "Back",
        textColor = "#FFFFFF",
        backgroundColor = "#424242",
        layout_width = "fill",
        layout_height = "44dp"
      }
    }
  },

  -- ================= SECTION 6: DIRECT DEVELOPER MESSAGE (WHATSAPP-STYLE UI) =================
  {
    LinearLayout,
    id = "devChatSection",
    orientation = "vertical",
    visibility = View.GONE,
    layout_width = "fill",

    {
      LinearLayout,
      orientation = "horizontal",
      layout_width = "fill",
      gravity = "center_vertical",
      backgroundColor = "#1E2A32",
      padding = "10dp",
      layout_marginBottom = "6dp",
      {
        TextView,
        id = "chatHeaderSubtitle",
        text = "Ibrahim Ansari ✓ (Developer)",
        textSize = "13sp",
        textColor = "#00E5FF",
        layout_width = "0dp",
        layout_weight = 1
      },
      {
        Button,
        id = "btnRefreshChat",
        text = "Refresh",
        textSize = "11sp",
        textColor = "#FFFFFF",
        backgroundColor = "#2E7D32",
        layout_width = "wrap_content",
        layout_height = "32dp",
        layout_marginRight = "6dp"
      },
      {
        Button,
        id = "btnBackFromChat",
        text = "Back",
        textSize = "11sp",
        textColor = "#FFFFFF",
        backgroundColor = "#424242",
        layout_width = "wrap_content",
        layout_height = "32dp"
      }
    },

    {
      ScrollView,
      id = "chatMessagesScroll",
      layout_width = "fill",
      layout_height = "250dp",
      backgroundColor = "#0D1418",
      padding = "8dp",
      layout_marginBottom = "8dp",
      {
        LinearLayout,
        id = "chatMessagesContainer",
        orientation = "vertical",
        layout_width = "fill"
      }
    },

    {
      LinearLayout,
      id = "chatBottomInputBar",
      orientation = "horizontal",
      layout_width = "fill",
      gravity = "center_vertical",
      backgroundColor = "#1F2C34",
      padding = "6dp",
      {
        EditText,
        id = "chatInputBox",
        hint = "Type a message...",
        hintTextColor = "#8696A0",
        textColor = "#FFFFFF",
        backgroundColor = "#2A3942",
        padding = "10dp",
        maxLines = 4,
        layout_width = "0dp",
        layout_weight = 1,
        layout_marginRight = "6dp"
      },
      {
        Button,
        id = "btnChatAction",
        text = "Record Voice",
        textSize = "12sp",
        textColor = "#FFFFFF",
        backgroundColor = "#00A884",
        layout_width = "wrap_content",
        layout_height = "44dp",
        paddingLeft = "12dp",
        paddingRight = "12dp"
      }
    }
  },

  -- ================= SECTION 7: GLOBAL NOTIFICATIONS & ANNOUNCEMENTS =================
  {
    LinearLayout,
    id = "notificationsSection",
    orientation = "vertical",
    visibility = View.GONE,
    layout_width = "fill",

    {
      TextView,
      text = "Official announcements & developer broadcasts:",
      textSize = "12sp",
      textColor = "#BBBBBB",
      layout_marginBottom = "8dp"
    },
    {
      ScrollView,
      layout_width = "fill",
      layout_height = "250dp",
      backgroundColor = "#191919",
      padding = "8dp",
      layout_marginBottom = "10dp",
      {
        LinearLayout,
        id = "notificationsListContainer",
        orientation = "vertical",
        layout_width = "fill"
      }
    },
    {
      Button,
      id = "btnSendGlobalNotif",
      text = "+ Send Notification to All Users (Admin)",
      visibility = View.GONE,
      textSize = "13sp",
      textColor = "#FFFFFF",
      backgroundColor = "#EF6C00",
      layout_width = "fill",
      layout_height = "44dp",
      layout_marginBottom = "8dp"
    },
    {
      Button,
      id = "btnBackFromNotifs",
      text = "Back",
      textColor = "#FFFFFF",
      backgroundColor = "#424242",
      layout_width = "fill",
      layout_height = "44dp"
    }
  }
}

-- Inflate Popup Dialog
local loadedView = loadlayout(popupLayout)
appMainTitle.setTypeface(Typeface.DEFAULT_BOLD)
activity.setTitle("BTP Voice Studio")

local mainDialog = AlertDialog.Builder(activity).create()
mainDialog.setView(loadedView)
mainDialog.setCancelable(false)
_G.mainDialog = mainDialog

pcall(function()
  mainDialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
  activity.getWindow().setBackgroundDrawableResource(android.R.color.transparent)
end)

mainDialog.setOnDismissListener(DialogInterface.OnDismissListener{
  onDismiss = function(d)
    is_recording_voice = false
    pcall(function()
      if mediaPlayer then mediaPlayer.release() end
      if sfxPlayer then sfxPlayer.release() end
      if statusTts then statusTts.shutdown() end
      if mediaRecorder then mediaRecorder.release() end
    end)
    activity.finish()
  end
})

mainDialog.show()

pcall(function()
  mainDialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
  mainDialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
end)

btnExitBottom.onClick = function()
  mainDialog.dismiss()
end

-- Update Home User Badge & Verified Controls
local function updateHomeUserBadge()
  if registered_user_name == "" then
    homeUserBadgeText.setText("User: Not Registered")
    btnSendGlobalNotif.setVisibility(View.GONE)
  else
    if isVerifiedDeveloperName(registered_user_name) then
      homeUserBadgeText.setText("Logged in as: " .. registered_user_name .. " ✓ (Verified Developer)")
      btnSendGlobalNotif.setVisibility(View.VISIBLE)
    else
      homeUserBadgeText.setText("Logged in as: " .. registered_user_name)
      btnSendGlobalNotif.setVisibility(View.GONE)
    end
  end
end
updateHomeUserBadge()

-- ================= GITHUB AUTO-UPDATE WITH RELEASE NOTES (SUPPORTS ENCRYPTED FILES) =================
local function performUpdate(mainCode, onlineVersion)
  if not mainCode or tostring(mainCode):gsub("%s+", "") == "" then
    Toast.makeText(activity, "Update failed: Empty update script.", Toast.LENGTH_SHORT).show()
    return
  end

  updateInProgress = true

  Thread(Runnable{
    run = function()
      local success = false
      local targetPath = PLUGIN_PATH

      if targetPath ~= "" then
        pcall(function()
          local tempPath = targetPath .. ".temp_update"
          local fos = FileOutputStream(tempPath)
          fos.write(String(mainCode).getBytes("UTF-8"))
          fos.flush()
          fos.close()

          local tempFile = File(tempPath)
          local origFile = File(targetPath)
          if tempFile.exists() and tempFile.length() > 50 then
            if origFile.exists() then origFile.delete() end
            if tempFile.renameTo(origFile) then
              success = true
            else
              -- Fallback direct stream overwrite if renameTo fails on scoped storage
              local fis = FileInputStream(tempFile)
              local outOrig = FileOutputStream(origFile, false)
              local buf = byte[4096]
              local len = fis.read(buf)
              while len ~= -1 do
                outOrig.write(buf, 0, len)
                len = fis.read(buf)
              end
              outOrig.flush()
              outOrig.close()
              fis.close()
              tempFile.delete()
              success = true
            end
          end
        end)
      end

      activity.runOnUiThread(Runnable{
        run = function()
          updateInProgress = false
          if success then
            -- Save updated version so update dialog will NOT show again after restart
            prefs.edit().putString("installed_app_version", onlineVersion).apply()
            playChatSoundEffect(SOUND_RECEIVE_PATH)

            AlertDialog.Builder(activity)
              .setTitle("Update Successful (v" .. onlineVersion .. ")")
              .setMessage("Successfully updated to version " .. onlineVersion .. ".\n\nTap OK to restart and apply changes.")
              .setCancelable(false)
              .setPositiveButton("OK", DialogInterface.OnClickListener{
                onClick = function(d, w)
                  pcall(function() if _G.mainDialog then _G.mainDialog.dismiss() _G.mainDialog = nil end end)
                  Handler(Looper.getMainLooper()).postDelayed(Runnable{
                    run = function()
                      local func, err = loadfile(targetPath)
                      if func then
                        pcall(func)
                      end
                    end
                  }, 800)
                end
              })
              .show()
          else
            Toast.makeText(activity, "Update write failed. Check storage permissions.", Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

local function checkGitHubUpdate()
  if updateInProgress then return end
  Thread(Runnable{
    run = function()
      local ts = tostring(System.currentTimeMillis())
      local code, resp = httpGetText(VERSION_URL .. "?t=" .. ts)
      if code == 200 and resp then
        local onlineVersion = tostring(resp):gsub("^%s*(.-)%s*$", "%1")
        local alreadyHandledVer = prefs.getString("dismissed_update_version", "")

        if onlineVersion ~= "" and onlineVersion ~= effective_current_version and onlineVersion ~= alreadyHandledVer then
          local code2, mainCode = httpGetText(UPDATE_CODE_URL .. "?t=" .. ts)
          local _, releaseNotes = httpGetText(RELEASE_NOTE_URL .. "?t=" .. ts)
          local noteBlock = ""
          if releaseNotes and tostring(releaseNotes):gsub("%s+", "") ~= "" then
            noteBlock = "\n\nWhat's New:\n" .. tostring(releaseNotes):gsub("^%s*(.-)%s*$", "%1")
          end

          if code2 == 200 and mainCode and tostring(mainCode):gsub("%s+", "") ~= "" then
            activity.runOnUiThread(Runnable{
              run = function()
                playChatSoundEffect(SOUND_RECEIVE_PATH)
                AlertDialog.Builder(activity)
                  .setTitle("Update Available (v" .. onlineVersion .. ")")
                  .setMessage("Current Version: " .. effective_current_version .. "\nNew Version: " .. onlineVersion .. noteBlock)
                  .setCancelable(false)
                  .setPositiveButton("Update Now", DialogInterface.OnClickListener{
                    onClick = function(d, w)
                      Toast.makeText(activity, "Downloading update...", Toast.LENGTH_SHORT).show()
                      performUpdate(mainCode, onlineVersion)
                    end
                  })
                  .setNegativeButton("Later", DialogInterface.OnClickListener{
                    onClick = function(d, w)
                      prefs.edit().putString("dismissed_update_version", onlineVersion).apply()
                    end
                  })
                  .show()
              end
            })
          end
        end
      end
    end
  }).start()
end

Handler(Looper.getMainLooper()).postDelayed(Runnable{
  run = function()
    checkGitHubUpdate()
  end
}, 2500)

-- Sync User Profile to Firebase (Only when user has registered a real name)
local function syncUserProfileToFirebase(uName)
  local cleanName = tostring(uName or ""):gsub("^%s*(.-)%s*$", "%1")
  if cleanName == "" or string.lower(cleanName) == "unknown user" then return end
  Thread(Runnable{
    run = function()
      local verified = isVerifiedDeveloperName(cleanName)
      local payload = string.format(
        '{"name":"%s","verified":%s,"deviceId":"%s","lastActive":%d}',
        escapeJson(cleanName),
        tostring(verified),
        escapeJson(device_user_id),
        os.time()
      )
      firebaseRequest("PATCH", "/users/" .. device_user_id, payload)
    end
  }).start()
end

-- Check Unread Developer Replies & Global Notifications on Startup
local function checkUnreadDeveloperRepliesAndBroadcasts()
  if registered_user_name == "" then return end
  Thread(Runnable{
    run = function()
      -- 1. Check Private Developer Reply
      local ok, resp = firebaseRequest("GET", "/users/" .. device_user_id, nil)
      if ok and resp ~= "" and resp ~= "null" then
        pcall(function()
          local obj = JSONObject(resp)
          local unreadCount = obj.optInt("unreadForUser", 0)
          if unreadCount > 0 then
            activity.runOnUiThread(Runnable{
              run = function()
                btnOpenDevMessage.setText("Direct Developer Message (" .. tostring(unreadCount) .. " New Reply)")
                btnOpenDevMessage.setBackgroundColor(Color.parseColor("#D84315"))
                playChatSoundEffect(SOUND_RECEIVE_PATH)
                speakStatusCue("Developer: " .. tostring(unreadCount) .. " New Notification")
                Toast.makeText(activity, "Developer: " .. tostring(unreadCount) .. " New Notification", Toast.LENGTH_LONG).show()
              end
            })
          end
        end)
      end

      -- 2. Check Global Announcements
      local okN, respN = firebaseRequest("GET", "/announcements", nil)
      if okN and respN ~= "" and respN ~= "null" then
        pcall(function()
          local rootObj = JSONObject(respN)
          local keysIter = rootObj.keys()
          local latestId = ""
          local latestTs = 0
          while keysIter.hasNext() do
            local k = tostring(keysIter.next())
            local item = rootObj.getJSONObject(k)
            local ts = item.optLong("timestamp", 0)
            if ts >= latestTs then
              latestTs = ts
              latestId = k
            end
          end
          if latestId ~= "" and latestId ~= last_seen_notif_id then
            activity.runOnUiThread(Runnable{
              run = function()
                btnOpenNotifications.setText("Notifications & Announcements [NEW]")
                btnOpenNotifications.setBackgroundColor(Color.parseColor("#D84315"))
                playChatSoundEffect(SOUND_RECEIVE_PATH)
              end
            })
          end
        end)
      end
    end
  }).start()
end

-- First-Time Name Registration Dialog
local function ensureUserRegistered(onSuccessCallback)
  if registered_user_name ~= "" then
    if onSuccessCallback then onSuccessCallback() end
    return
  end

  local nameInput = EditText(activity)
  nameInput.setHint("Enter your full name...")
  nameInput.setSingleLine(true)

  local dlg = AlertDialog.Builder(activity)
    .setTitle("Welcome to BTP Voice Studio")
    .setMessage("Please enter your name to continue:")
    .setView(nameInput)
    .setCancelable(false)
    .setPositiveButton("Continue", DialogInterface.OnClickListener{
      onClick = function(d, w)
        local entered = tostring(nameInput.text):gsub("^%s*(.-)%s*$", "%1")
        if entered == "" then
          Toast.makeText(activity, "Name is required to register.", Toast.LENGTH_SHORT).show()
          ensureUserRegistered(onSuccessCallback)
          return
        end
        registered_user_name = entered
        prefs.edit().putString("registered_user_name", entered).apply()
        updateHomeUserBadge()
        syncUserProfileToFirebase(entered)
        if onSuccessCallback then onSuccessCallback() end
      end
    })
    .create()
  dlg.show()
end

Handler().postDelayed(Runnable{
  run = function()
    ensureUserRegistered(function()
      syncUserProfileToFirebase(registered_user_name)
      checkUnreadDeveloperRepliesAndBroadcasts()
    end)
  end
}, 400)

-- Helper to Refresh Voice Spinners Across App
local podcastSpeakerRows = {}
local function refreshAllVoiceSpinners()
  local vNames = {}
  for _, v in ipairs(voices) do
    table.insert(vNames, v.name)
  end
  voiceSpinner.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, vNames))
  for _, row in ipairs(podcastSpeakerRows) do
    if row.spinner then
      local prevPos = row.spinner.getSelectedItemPosition()
      row.spinner.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, vNames))
      if prevPos >= 0 and prevPos < #vNames then
        row.spinner.setSelection(prevPos)
      end
    end
  end
end

refreshAllVoiceSpinners()

local langNames = {}
for _, l in ipairs(languages) do
  table.insert(langNames, l.name)
end
accentSpinner.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, langNames))

local emotionNames = {}
for _, e in ipairs(emotions) do
  table.insert(emotionNames, e.name)
end
emotionSpinner.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, emotionNames))
customIdEmotionSpinner.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, emotionNames))

-- Live Fetch Official Voices from Cartesia API
local function fetchOfficialVoicesFromCartesia()
  Toast.makeText(activity, "Fetching official voices from Cartesia...", Toast.LENGTH_SHORT).show()
  Thread(Runnable{
    run = function()
      local keys = getActiveKeysList()
      local fetchedList = nil
      local errStr = "Unknown network error"

      for _, apiKey in ipairs(keys) do
        local ok, err = pcall(function()
          local urlObj = URL("https://api.cartesia.ai/voices?limit=100")
          local conn = urlObj.openConnection()
          conn.setRequestMethod("GET")
          conn.setRequestProperty("Authorization", "Bearer " .. apiKey)
          conn.setRequestProperty("Cartesia-Version", "2024-11-13")
          conn.setRequestProperty("Accept", "application/json")
          conn.setConnectTimeout(15000)
          conn.setReadTimeout(25000)

          local code = conn.getResponseCode()
          if code == 200 then
            local reader = BufferedReader(InputStreamReader(conn.getInputStream(), "UTF-8"))
            local sb = StringBuilder()
            local line = reader.readLine()
            while line do
              sb.append(line)
              line = reader.readLine()
            end
            reader.close()
            conn.disconnect()

            local rawResp = tostring(sb.toString()):gsub("^%s*(.-)%s*$", "%1")
            local jsonArr = nil
            if rawResp:sub(1, 1) == "{" then
              local rootObj = JSONObject(rawResp)
              if rootObj.has("data") then
                jsonArr = rootObj.getJSONArray("data")
              elseif rootObj.has("voices") then
                jsonArr = rootObj.getJSONArray("voices")
              end
            elseif rawResp:sub(1, 1) == "[" then
              jsonArr = JSONArray(rawResp)
            end

            if jsonArr then
              local tempList = {}
              local saveArr = JSONArray()
              for i = 0, jsonArr.length() - 1 do
                local item = jsonArr.getJSONObject(i)
                local vid = tostring(item.optString("id", ""))
                local vname = tostring(item.optString("name", "Voice"))
                local vlang = tostring(item.optString("language", ""))
                if vid ~= "" then
                  local displayLabel = vname .. (vlang ~= "" and (" [" .. string.upper(vlang) .. "]") or "")
                  table.insert(tempList, {name = displayLabel, id = vid})
                  local jObj = JSONObject()
                  jObj.put("name", displayLabel)
                  jObj.put("id", vid)
                  saveArr.put(jObj)
                end
              end
              if #tempList > 0 then
                fetchedList = tempList
                prefs.edit().putString("cached_official_voices", saveArr.toString()).apply()
              else
                errStr = "Server returned 0 voices"
              end
            else
              errStr = "Unexpected response format"
            end
          else
            local errStream = conn.getErrorStream()
            local errBody = ""
            if errStream then
              local reader = BufferedReader(InputStreamReader(errStream, "UTF-8"))
              local line = reader.readLine()
              while line do
                errBody = errBody .. line
                line = reader.readLine()
              end
              reader.close()
            end
            conn.disconnect()
            errStr = "HTTP " .. tostring(code) .. (errBody ~= "" and (": " .. errBody) or "")
          end
        end)
        if fetchedList then
          break
        elseif not ok then
          errStr = tostring(err)
        end
      end

      activity.runOnUiThread(Runnable{
        run = function()
          if fetchedList and #fetchedList > 0 then
            voices = fetchedList
            refreshAllVoiceSpinners()
            Toast.makeText(activity, "Loaded " .. tostring(#voices) .. " official voices!", Toast.LENGTH_LONG).show()
          else
            Toast.makeText(activity, "Could not fetch voices: " .. errStr, Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

-- Search Voice Dialog
local function openVoiceSearchDialog(targetSpinner)
  local searchBox = EditText(activity)
  searchBox.setHint("Type voice name or language (e.g. Hindi, Rohan, Female)...")

  AlertDialog.Builder(activity)
    .setTitle("Search Voice")
    .setView(searchBox)
    .setPositiveButton("Find", DialogInterface.OnClickListener{
      onClick = function(d, w)
        local query = string.lower(tostring(searchBox.text):gsub("^%s*(.-)%s*$", "%1"))
        if query == "" then return end
        local matchedNames = {}
        local matchedIndices = {}
        for idx, v in ipairs(voices) do
          if string.lower(v.name):find(query, 1, true) then
            table.insert(matchedNames, v.name)
            table.insert(matchedIndices, idx - 1)
          end
        end

        if #matchedNames == 0 then
          Toast.makeText(activity, "No voice found matching: " .. query, Toast.LENGTH_SHORT).show()
        else
          AlertDialog.Builder(activity)
            .setTitle("Select Matching Voice (" .. tostring(#matchedNames) .. ")")
            .setItems(matchedNames, DialogInterface.OnClickListener{
              onClick = function(d2, which)
                targetSpinner.setSelection(matchedIndices[which + 1])
              end
            })
            .show()
        end
      end
    })
    .setNegativeButton("Cancel", nil)
    .show()
end

-- Refresh Voice Library List UI
local function buildVoiceLibraryUI()
  libraryItemsContainer.removeAllViews()
  local files = libraryDir.listFiles()
  if not files or #files == 0 then
    local emptyTv = TextView(activity)
    emptyTv.setText("No saved audios yet. Generate any voice or podcast and it will appear here automatically.")
    emptyTv.setTextColor(Color.parseColor("#888888"))
    emptyTv.setPadding(10, 20, 10, 20)
    libraryItemsContainer.addView(emptyTv)
    return
  end

  local fileList = {}
  for i = 0, #files - 1 do
    table.insert(fileList, files[i])
  end
  table.sort(fileList, function(a, b)
    return a.lastModified() > b.lastModified()
  end)

  for _, f in ipairs(fileList) do
    local fPath = tostring(f.getAbsolutePath())
    local fName = tostring(f.getName())

    local card = LinearLayout(activity)
    card.setOrientation(LinearLayout.VERTICAL)
    card.setBackgroundColor(Color.parseColor("#222222"))
    card.setPadding(24, 18, 24, 18)
    local lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
    lp.setMargins(0, 0, 0, 16)
    card.setLayoutParams(lp)

    local titleTv = TextView(activity)
    titleTv.setText(fName)
    titleTv.setTextColor(Color.parseColor("#FFFFFF"))
    titleTv.setTextSize(13)
    card.addView(titleTv)

    local btnRow = LinearLayout(activity)
    btnRow.setOrientation(LinearLayout.HORIZONTAL)
    btnRow.setPadding(0, 12, 0, 0)

    local btnLibPlay = Button(activity)
    btnLibPlay.setText("Play")
    btnLibPlay.setTextColor(Color.WHITE)
    btnLibPlay.setBackgroundColor(Color.parseColor("#2E7D32"))
    btnLibPlay.onClick = function()
      if mediaPlayer.isPlaying() and activePlayerBtn == btnLibPlay then
        mediaPlayer.pause()
        btnLibPlay.setText("Play")
      else
        playAudioFile(fPath, btnLibPlay, nil)
      end
    end

    local btnLibDownload = Button(activity)
    btnLibDownload.setText("Download")
    btnLibDownload.setTextColor(Color.WHITE)
    btnLibDownload.setBackgroundColor(Color.parseColor("#1565C0"))
    btnLibDownload.onClick = function()
      local cleanName = fName:gsub("%.mp3$", "")
      local ok, savedPath, err = saveToPublicStorage(fPath, cleanName)
      if ok and savedPath ~= "" then
        Toast.makeText(activity, "Downloaded: " .. savedPath, Toast.LENGTH_LONG).show()
      else
        Toast.makeText(activity, "Download error: " .. tostring(err), Toast.LENGTH_SHORT).show()
      end
    end

    local btnLibShare = Button(activity)
    btnLibShare.setText("Share")
    btnLibShare.setTextColor(Color.WHITE)
    btnLibShare.setBackgroundColor(Color.parseColor("#6A1B9A"))
    btnLibShare.onClick = function()
      shareAudioFile(fPath, fName:gsub("%.mp3$", ""))
    end

    local btnLibDel = Button(activity)
    btnLibDel.setText("Delete")
    btnLibDel.setTextColor(Color.WHITE)
    btnLibDel.setBackgroundColor(Color.parseColor("#B71C1C"))
    btnLibDel.onClick = function()
      pcall(function()
        if mediaPlayer.isPlaying() then mediaPlayer.stop() end
        f.delete()
      end)
      buildVoiceLibraryUI()
      Toast.makeText(activity, "Deleted from Library", Toast.LENGTH_SHORT).show()
    end

    btnRow.addView(btnLibPlay)
    btnRow.addView(btnLibDownload)
    btnRow.addView(btnLibShare)
    btnRow.addView(btnLibDel)
    card.addView(btnRow)
    libraryItemsContainer.addView(card)
  end
end

-- Load & Render Global Announcements
local function loadGlobalNotifications()
  notificationsListContainer.removeAllViews()
  local loadTv = TextView(activity)
  loadTv.setText("Loading notifications...")
  loadTv.setTextColor(Color.parseColor("#AAAAAA"))
  loadTv.setPadding(12, 12, 12, 12)
  notificationsListContainer.addView(loadTv)

  Thread(Runnable{
    run = function()
      local ok, resp = firebaseRequest("GET", "/announcements", nil)
      local items = {}
      if ok and resp ~= "" and resp ~= "null" then
        pcall(function()
          local rootObj = JSONObject(resp)
          local keysIter = rootObj.keys()
          while keysIter.hasNext() do
            local k = tostring(keysIter.next())
            local obj = rootObj.getJSONObject(k)
            table.insert(items, {
              id = k,
              title = tostring(obj.optString("title", "Announcement")),
              message = tostring(obj.optString("message", "")),
              sender = tostring(obj.optString("sender", "Ibrahim Ansari")),
              dateStr = tostring(obj.optString("dateStr", "")),
              timestamp = obj.optLong("timestamp", 0)
            })
          end
          table.sort(items, function(a, b)
            return a.timestamp > b.timestamp
          end)
        end)
      end

      activity.runOnUiThread(Runnable{
        run = function()
          notificationsListContainer.removeAllViews()
          btnOpenNotifications.setText("Notifications & Announcements")
          btnOpenNotifications.setBackgroundColor(Color.parseColor("#EF6C00"))

          if #items == 0 then
            local emptyTv = TextView(activity)
            emptyTv.setText("No notifications posted yet.")
            emptyTv.setTextColor(Color.parseColor("#888888"))
            emptyTv.setPadding(12, 20, 12, 20)
            notificationsListContainer.addView(emptyTv)
            return
          end

          last_seen_notif_id = items[1].id
          prefs.edit().putString("last_seen_notif_id", last_seen_notif_id).apply()

          for _, item in ipairs(items) do
            local card = TextView(activity)
            local fullMsg = item.title .. " (" .. item.sender .. " ✓ - " .. item.dateStr .. ")\n" .. item.message
            card.setText(fullMsg)
            card.setTextColor(Color.WHITE)
            card.setTextSize(13)
            card.setBackgroundColor(Color.parseColor("#242424"))
            card.setPadding(20, 16, 20, 16)
            local lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            lp.setMargins(0, 0, 0, 12)
            card.setLayoutParams(lp)
            notificationsListContainer.addView(card)
          end
        end
      })
    end
  }).start()
end

-- Navigation Helper
local activeChatTargetUserId = device_user_id
local activeChatMode = "user"
local lastLoadedMsgCount = 0

local function showSection(target)
  homeMenuSection.setVisibility(View.GONE)
  ttsSection.setVisibility(View.GONE)
  podcastSection.setVisibility(View.GONE)
  customIdSection.setVisibility(View.GONE)
  librarySection.setVisibility(View.GONE)
  devChatSection.setVisibility(View.GONE)
  notificationsSection.setVisibility(View.GONE)
  target.setVisibility(View.VISIBLE)

  if target == homeMenuSection then
    appMainTitle.setText("BTP Voice Studio")
    headerDevLabel.setVisibility(View.VISIBLE)
    btnClosePlayerTop.setVisibility(View.GONE)
  else
    headerDevLabel.setVisibility(View.GONE)
    if target == ttsSection then
      appMainTitle.setText("Unique Voice to Audio")
      btnClosePlayerTop.setVisibility(View.VISIBLE)
    elseif target == podcastSection then
      appMainTitle.setText("Podcast Mode")
      btnClosePlayerTop.setVisibility(View.VISIBLE)
    elseif target == customIdSection then
      appMainTitle.setText("Custom Voice ID")
      btnClosePlayerTop.setVisibility(View.VISIBLE)
    elseif target == librarySection then
      appMainTitle.setText("Voice Library")
      btnClosePlayerTop.setVisibility(View.GONE)
      buildVoiceLibraryUI()
    elseif target == devChatSection then
      appMainTitle.setText("Direct Developer Chat")
      btnClosePlayerTop.setVisibility(View.GONE)
    elseif target == notificationsSection then
      appMainTitle.setText("Notifications")
      btnClosePlayerTop.setVisibility(View.GONE)
      loadGlobalNotifications()
    end
  end
end

btnClosePlayerTop.onClick = function()
  pcall(function()
    if mediaPlayer.isPlaying() then mediaPlayer.stop() end
    mediaPlayer.reset()
  end)
  is_audio_ready = false
  btnPlayPause.setText("Play")
  btnPodcastPlayPause.setText("Play")
  btnCustomIdPlayPause.setText("Play")
  playerControlsLayout.setVisibility(View.GONE)
  podcastPlayerControls.setVisibility(View.GONE)
  customIdPlayerControls.setVisibility(View.GONE)
  showSection(homeMenuSection)
  Toast.makeText(activity, "Player closed. Returned to main window.", Toast.LENGTH_SHORT).show()
end

btnOpenUniqueVoice.onClick = function() showSection(ttsSection) end
btnOpenPodcastMode.onClick = function() showSection(podcastSection) end
btnOpenCustomIdMode.onClick = function() showSection(customIdSection) end
btnOpenVoiceLibrary.onClick = function() showSection(librarySection) end
btnOpenNotifications.onClick = function() showSection(notificationsSection) end

-- Admin Broadcast Notification Dialog
btnSendGlobalNotif.onClick = function()
  if not isVerifiedDeveloperName(registered_user_name) then return end

  local container = LinearLayout(activity)
  container.setOrientation(LinearLayout.VERTICAL)
  container.setPadding(36, 20, 36, 10)

  local titleInput = EditText(activity)
  titleInput.setHint("Notification Title (e.g. New Voices Added!)")
  titleInput.setSingleLine(true)
  container.addView(titleInput)

  local msgInput = EditText(activity)
  msgInput.setHint("Write announcement message for all users...")
  msgInput.setMinLines(3)
  container.addView(msgInput)

  AlertDialog.Builder(activity)
    .setTitle("Send Notification to All Users")
    .setView(container)
    .setPositiveButton("Send Now", DialogInterface.OnClickListener{
      onClick = function(d, w)
        local tStr = tostring(titleInput.text):gsub("^%s*(.-)%s*$", "%1")
        local mStr = tostring(msgInput.text):gsub("^%s*(.-)%s*$", "%1")
        if tStr == "" or mStr == "" then
          Toast.makeText(activity, "Please enter title and message.", Toast.LENGTH_SHORT).show()
          return
        end

        playChatSoundEffect(SOUND_SEND_PATH)
        Thread(Runnable{
          run = function()
            local payload = string.format(
              '{"title":"%s","message":"%s","sender":"%s","dateStr":"%s","timestamp":%d}',
              escapeJson(tStr),
              escapeJson(mStr),
              escapeJson(registered_user_name),
              os.date("%d %b %Y"),
              os.time()
            )
            local ok = firebaseRequest("POST", "/announcements", payload)
            activity.runOnUiThread(Runnable{
              run = function()
                if ok then
                  Toast.makeText(activity, "Notification sent to all users!", Toast.LENGTH_SHORT).show()
                  loadGlobalNotifications()
                else
                  Toast.makeText(activity, "Failed to send notification.", Toast.LENGTH_SHORT).show()
                end
              end
            })
          end
        }).start()
      end
    })
    .setNegativeButton("Cancel", nil)
    .show()
end

local function goHomeStopAudio()
  pcall(function()
    if mediaPlayer.isPlaying() then mediaPlayer.pause() end
  end)
  showSection(homeMenuSection)
end

btnBackFromTts.onClick = goHomeStopAudio
btnBackFromPodcast.onClick = goHomeStopAudio
btnBackFromCustomId.onClick = goHomeStopAudio
btnBackFromLibrary.onClick = goHomeStopAudio
btnBackFromChat.onClick = goHomeStopAudio
btnBackFromNotifs.onClick = goHomeStopAudio

-- ================= ORIGINAL VOICE SAMPLE PREVIEW =================
btnPlayVoiceSample.onClick = function()
  local selectedVoice = voices[voiceSpinner.getSelectedItemPosition() + 1]
  local cleanVoiceName = selectedVoice.name:match("^(.-)%s*%-") or selectedVoice.name:match("^(.-)%s*%[") or selectedVoice.name
  local sampleCacheFile = File(cacheDir .. "/sample_" .. selectedVoice.id .. ".mp3")

  if sampleCacheFile.exists() and sampleCacheFile.length() > 100 then
    Toast.makeText(activity, "Playing " .. cleanVoiceName .. " original voice sample...", Toast.LENGTH_SHORT).show()
    playAudioFile(sampleCacheFile.getAbsolutePath(), nil, nil)
    return
  end

  btnPlayVoiceSample.setEnabled(false)
  btnPlayVoiceSample.setText("Loading...")
  Toast.makeText(activity, "Fetching original sample for " .. cleanVoiceName .. "...", Toast.LENGTH_SHORT).show()

  local samplePhrase = "Hi, main BTP Unique Voice Assistant hoon. Yeh " .. cleanVoiceName .. " ka sample hai."

  Thread(Runnable{
    run = function()
      local ok, _, errDetail = requestCartesiaSpeech(samplePhrase, selectedVoice.id, "hi", nil, sampleCacheFile.getAbsolutePath())
      activity.runOnUiThread(Runnable{
        run = function()
          btnPlayVoiceSample.setEnabled(true)
          btnPlayVoiceSample.setText("Sample")
          if ok then
            playAudioFile(sampleCacheFile.getAbsolutePath(), nil, nil)
          else
            Toast.makeText(activity, "Sample error: " .. tostring(errDetail), Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

btnSearchVoiceQuick.onClick = function()
  openVoiceSearchDialog(voiceSpinner)
end

btnLoadOfficialQuick.onClick = function()
  fetchOfficialVoicesFromCartesia()
end

-- Live Character Counter
inputText.addTextChangedListener{
  onTextChanged = function(s, start, before, count)
    charCountText.setText("Characters: " .. tostring(string.len(tostring(s))))
  end
}

-- ================= UNIQUE VOICE TO AUDIO LOGIC =================
btnGenerate.onClick = function()
  local raw_text = tostring(inputText.text):gsub("^%s*(.-)%s*$", "%1")
  if raw_text == "" then
    Toast.makeText(activity, "Please enter text first.", Toast.LENGTH_SHORT).show()
    speakStatusCue("Please enter text first")
    return
  end

  pcall(function() if mediaPlayer.isPlaying() then mediaPlayer.stop() end end)
  btnPlayPause.setText("Play")

  btnGenerate.setEnabled(false)
  btnGenerate.setText("Generating...")
  progressLayout.setVisibility(View.VISIBLE)
  playerControlsLayout.setVisibility(View.GONE)

  local selectedVoice = voices[voiceSpinner.getSelectedItemPosition() + 1]
  local selectedLang = languages[accentSpinner.getSelectedItemPosition() + 1]
  local selectedEmotion = emotions[emotionSpinner.getSelectedItemPosition() + 1]
  local outPath = cacheDir .. "/btp_single_latest.mp3"

  Thread(Runnable{
    run = function()
      local ok, usedLang, errDetail = requestCartesiaSpeech(raw_text, selectedVoice.id, selectedLang.code, selectedEmotion, outPath)

      activity.runOnUiThread(Runnable{
        run = function()
          btnGenerate.setEnabled(true)
          btnGenerate.setText("Generate Audio")
          progressLayout.setVisibility(View.GONE)

          if ok then
            local libSavedPath = addToInternalLibrary(outPath, "Voice")
            current_active_audio_path = libSavedPath
            is_audio_ready = true

            playAudioFile(current_active_audio_path, btnPlayPause, nil)
            statusText.setText("Generated & Saved to Library! (" .. string.upper(usedLang) .. " | " .. selectedEmotion.name .. ")")
            playerControlsLayout.setVisibility(View.VISIBLE)
          else
            Toast.makeText(activity, "API Error: " .. tostring(errDetail), Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

btnPlayPause.onClick = function()
  if not is_audio_ready then return end
  if mediaPlayer.isPlaying() then
    mediaPlayer.pause()
    btnPlayPause.setText("Play")
  else
    playAudioFile(current_active_audio_path, btnPlayPause, nil)
  end
end

btnSave.onClick = function()
  if not is_audio_ready then return end
  local renameInput = EditText(activity)
  renameInput.setHint("Enter audio name")
  renameInput.setText("Unique_Voice_" .. os.date("%H%M%S"))

  AlertDialog.Builder(activity)
    .setTitle("Download Audio")
    .setView(renameInput)
    .setPositiveButton("Download", DialogInterface.OnClickListener{
      onClick = function(dialog, which)
        local fname = tostring(renameInput.text):gsub('[\\/:*?"<>|]', "_"):gsub("^%s*(.-)%s*$", "%1")
        if fname == "" then fname = "Unique_Voice" end
        local ok, savedPath, err = saveToPublicStorage(current_active_audio_path, fname)
        if ok and savedPath ~= "" then
          Toast.makeText(activity, "Saved: " .. savedPath, Toast.LENGTH_LONG).show()
        else
          Toast.makeText(activity, "Save failed: " .. tostring(err), Toast.LENGTH_SHORT).show()
        end
      end
    })
    .setNegativeButton("Cancel", nil)
    .show()
end

btnShare.onClick = function()
  if not is_audio_ready then return end
  shareAudioFile(current_active_audio_path, "Unique_Voice")
end

-- ================= MULTI-SPEAKER PODCAST LOGIC =================
local podcastMergedPath = cacheDir .. "/btp_podcast_merged.mp3"
local is_podcast_ready = false

local function addPodcastSpeakerRow(defaultVoiceIndex)
  local rowIdx = #podcastSpeakerRows + 1

  local card = LinearLayout(activity)
  card.setOrientation(LinearLayout.VERTICAL)
  card.setBackgroundColor(Color.parseColor("#242424"))
  card.setPadding(18, 14, 18, 14)
  local lp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
  lp.setMargins(0, 0, 0, 12)
  card.setLayoutParams(lp)

  local topBar = LinearLayout(activity)
  topBar.setOrientation(LinearLayout.HORIZONTAL)

  local lbl = TextView(activity)
  lbl.setText("Speaker " .. tostring(rowIdx) .. ":")
  lbl.setTextColor(Color.parseColor("#FFD54F"))
  lbl.setTextSize(13)
  local lblLp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1)
  lbl.setLayoutParams(lblLp)
  topBar.addView(lbl)

  local sp = Spinner(activity)
  sp.setBackgroundColor(Color.parseColor("#2C2C2C"))
  local vNames = {}
  for _, v in ipairs(voices) do table.insert(vNames, v.name) end
  sp.setAdapter(ArrayAdapter(activity, android.R.layout.simple_spinner_dropdown_item, vNames))
  if defaultVoiceIndex and defaultVoiceIndex <= #vNames then
    sp.setSelection(defaultVoiceIndex - 1)
  end

  local et = EditText(activity)
  et.setHint("Enter Speaker " .. tostring(rowIdx) .. " dialogue...")
  et.setHintTextColor(Color.parseColor("#888888"))
  et.setTextColor(Color.WHITE)
  et.setBackgroundColor(Color.parseColor("#181818"))
  et.setPadding(16, 12, 16, 12)
  et.setMinLines(2)

  card.addView(topBar)
  card.addView(sp)
  card.addView(et)
  podcastSpeakersContainer.addView(card)

  table.insert(podcastSpeakerRows, {spinner = sp, editText = et, card = card})

  podcastSpeakersScroll.post(Runnable{
    run = function()
      podcastSpeakersScroll.fullScroll(View.FOCUS_DOWN)
    end
  })
end

addPodcastSpeakerRow(1)
addPodcastSpeakerRow(4)

btnAddPodcastSpeaker.onClick = function()
  addPodcastSpeakerRow((#podcastSpeakerRows % #voices) + 1)
end

btnGeneratePodcast.onClick = function()
  local turns = {}
  for i, row in ipairs(podcastSpeakerRows) do
    local txt = tostring(row.editText.text):gsub("^%s*(.-)%s*$", "%1")
    if txt ~= "" then
      local vObj = voices[row.spinner.getSelectedItemPosition() + 1]
      table.insert(turns, {text = txt, voiceId = vObj.id})
    end
  end

  if #turns == 0 then
    Toast.makeText(activity, "Please enter dialogue for at least one speaker.", Toast.LENGTH_SHORT).show()
    return
  end

  btnGeneratePodcast.setEnabled(false)
  podcastPlayerControls.setVisibility(View.GONE)
  podcastStatusText.setText("Generating " .. tostring(#turns) .. " speaker parts...")

  Thread(Runnable{
    run = function()
      local partFiles = {}
      local allOk = true
      local failReason = ""

      for idx, turn in ipairs(turns) do
        activity.runOnUiThread(Runnable{
          run = function()
            podcastStatusText.setText("Generating part " .. tostring(idx) .. " of " .. tostring(#turns) .. "...")
          end
        })
        local partPath = cacheDir .. "/pod_part_" .. tostring(idx) .. ".mp3"
        local ok, _, err = requestCartesiaSpeech(turn.text, turn.voiceId, "auto", nil, partPath)
        if ok then
          table.insert(partFiles, partPath)
        else
          allOk = false
          failReason = err
          break
        end
      end

      if allOk and #partFiles > 0 then
        local mergeOk, mergeErr = pcall(function()
          local outStream = FileOutputStream(podcastMergedPath)
          local buf = byte[4096]
          for _, pFile in ipairs(partFiles) do
            local inStream = FileInputStream(pFile)
            local len = inStream.read(buf)
            while len ~= -1 do
              outStream.write(buf, 0, len)
              len = inStream.read(buf)
            end
            inStream.close()
          end
          outStream.flush()
          outStream.close()
        end)

        activity.runOnUiThread(Runnable{
          run = function()
            btnGeneratePodcast.setEnabled(true)
            if mergeOk then
              local libSaved = addToInternalLibrary(podcastMergedPath, "Podcast")
              podcastMergedPath = libSaved
              is_podcast_ready = true
              podcastStatusText.setText("Podcast Merged & Saved to Library!")
              podcastPlayerControls.setVisibility(View.VISIBLE)
              playAudioFile(podcastMergedPath, btnPodcastPlayPause, nil)
            else
              podcastStatusText.setText("Merge failed: " .. tostring(mergeErr))
            end
          end
        })
      else
        activity.runOnUiThread(Runnable{
          run = function()
            btnGeneratePodcast.setEnabled(true)
            podcastStatusText.setText("Error: " .. tostring(failReason))
          end
        })
      end
    end
  }).start()
end

btnPodcastPlayPause.onClick = function()
  if not is_podcast_ready then return end
  if mediaPlayer.isPlaying() then
    mediaPlayer.pause()
    btnPodcastPlayPause.setText("Play")
  else
    playAudioFile(podcastMergedPath, btnPodcastPlayPause, nil)
  end
end

btnPodcastSave.onClick = function()
  if not is_podcast_ready then return end
  local ok, savedPath, err = saveToPublicStorage(podcastMergedPath, "BTP_Podcast_" .. os.date("%H%M%S"))
  if ok and savedPath ~= "" then
    Toast.makeText(activity, "Podcast Downloaded: " .. savedPath, Toast.LENGTH_LONG).show()
  else
    Toast.makeText(activity, "Download failed: " .. tostring(err), Toast.LENGTH_SHORT).show()
  end
end

btnPodcastShare.onClick = function()
  if not is_podcast_ready then return end
  shareAudioFile(podcastMergedPath, "BTP_Podcast")
end

-- ================= CUSTOM VOICE ID STUDIO LOGIC =================
local customIdAudioPath = cacheDir .. "/btp_custom_id.mp3"
local is_custom_id_ready = false

btnGenerateCustomId.onClick = function()
  local vId = tostring(customVoiceIdInput.text):gsub("%s+", "")
  local txt = tostring(customIdTextInput.text):gsub("^%s*(.-)%s*$", "%1")

  if vId == "" or txt == "" then
    Toast.makeText(activity, "Please paste Voice ID and enter text.", Toast.LENGTH_SHORT).show()
    return
  end

  btnGenerateCustomId.setEnabled(false)
  btnGenerateCustomId.setText("Generating...")
  customIdPlayerControls.setVisibility(View.GONE)
  local selectedEmotion = emotions[customIdEmotionSpinner.getSelectedItemPosition() + 1]

  Thread(Runnable{
    run = function()
      local ok, _, err = requestCartesiaSpeech(txt, vId, "auto", selectedEmotion, customIdAudioPath)
      activity.runOnUiThread(Runnable{
        run = function()
          btnGenerateCustomId.setEnabled(true)
          btnGenerateCustomId.setText("Generate with Custom ID")
          if ok then
            local libSaved = addToInternalLibrary(customIdAudioPath, "CustomID")
            customIdAudioPath = libSaved
            is_custom_id_ready = true
            customIdPlayerControls.setVisibility(View.VISIBLE)
            playAudioFile(customIdAudioPath, btnCustomIdPlayPause, nil)
            Toast.makeText(activity, "Generated & Saved to Voice Library!", Toast.LENGTH_SHORT).show()
          else
            Toast.makeText(activity, "Error: " .. tostring(err), Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

btnCustomIdPlayPause.onClick = function()
  if not is_custom_id_ready then return end
  if mediaPlayer.isPlaying() then
    mediaPlayer.pause()
    btnCustomIdPlayPause.setText("Play")
  else
    playAudioFile(customIdAudioPath, btnCustomIdPlayPause, nil)
  end
end

btnCustomIdSave.onClick = function()
  if not is_custom_id_ready then return end
  local ok, savedPath, err = saveToPublicStorage(customIdAudioPath, "Custom_ID_Voice_" .. os.date("%H%M%S"))
  if ok and savedPath ~= "" then
    Toast.makeText(activity, "Downloaded: " .. savedPath, Toast.LENGTH_LONG).show()
  end
end

btnCustomIdShare.onClick = function()
  if not is_custom_id_ready then return end
  shareAudioFile(customIdAudioPath, "Custom_ID_Voice")
end

-- ================= DIRECT DEVELOPER MESSAGE & ADMIN CHAT ENGINE =================
chatInputBox.addTextChangedListener{
  onTextChanged = function(s, start, before, count)
    if is_recording_voice then return end
    local typed = tostring(s):gsub("^%s*(.-)%s*$", "%1")
    if typed == "" then
      btnChatAction.setText("Record Voice")
      btnChatAction.setBackgroundColor(Color.parseColor("#00A884"))
    else
      btnChatAction.setText("Send")
      btnChatAction.setBackgroundColor(Color.parseColor("#1565C0"))
    end
  end
}

-- Unified WhatsApp-Style Chat Thread
local function loadChatMessages(targetUserId, playReceiveSoundIfNew)
  chatMessagesContainer.removeAllViews()
  local loadingTv = TextView(activity)
  loadingTv.setText("Loading conversation...")
  loadingTv.setTextColor(Color.parseColor("#8696A0"))
  loadingTv.setPadding(12, 12, 12, 12)
  chatMessagesContainer.addView(loadingTv)

  Thread(Runnable{
    run = function()
      local ok, resp = firebaseRequest("GET", "/messages/" .. targetUserId, nil)
      local msgList = {}

      if ok and resp ~= "" and resp ~= "null" then
        pcall(function()
          local rootObj = JSONObject(resp)
          local keysIter = rootObj.keys()
          while keysIter.hasNext() do
            local k = tostring(keysIter.next())
            local mObj = rootObj.getJSONObject(k)
            table.insert(msgList, {
              id = k,
              sender = tostring(mObj.optString("sender", "user")),
              senderName = tostring(mObj.optString("senderName", "User")),
              msgType = tostring(mObj.optString("type", "text")),
              content = tostring(mObj.optString("content", "")),
              timestamp = mObj.optLong("timestamp", 0)
            })
          end
          table.sort(msgList, function(a, b)
            return a.timestamp < b.timestamp
          end)
        end)
      end

      if activeChatMode == "user" then
        firebaseRequest("PATCH", "/users/" .. targetUserId, '{"unreadForUser":0}')
      elseif activeChatMode == "admin" then
        firebaseRequest("PATCH", "/users/" .. targetUserId, '{"unreadForAdmin":0}')
      end

      activity.runOnUiThread(Runnable{
        run = function()
          chatMessagesContainer.removeAllViews()

          if #msgList > lastLoadedMsgCount and playReceiveSoundIfNew then
            playChatSoundEffect(SOUND_RECEIVE_PATH)
          end
          lastLoadedMsgCount = #msgList

          if activeChatMode == "user" then
            btnOpenDevMessage.setText("Direct Developer Message")
            btnOpenDevMessage.setBackgroundColor(Color.parseColor("#1565C0"))
          end

          if #msgList == 0 then
            local emptyTv = TextView(activity)
            emptyTv.setText("No messages yet. Send a text or voice message below!")
            emptyTv.setTextColor(Color.parseColor("#8696A0"))
            emptyTv.setPadding(16, 24, 16, 24)
            chatMessagesContainer.addView(emptyTv)
            return
          end

          for idx, m in ipairs(msgList) do
            local isOutgoing = (activeChatMode == "user" and m.sender == "user") or (activeChatMode == "admin" and m.sender == "developer")

            local rowWrapper = LinearLayout(activity)
            rowWrapper.setOrientation(LinearLayout.VERTICAL)
            rowWrapper.setGravity(isOutgoing and Gravity.RIGHT or Gravity.LEFT)
            local wrapLp = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT)
            wrapLp.setMargins(0, 0, 0, 10)
            rowWrapper.setLayoutParams(wrapLp)

            local displaySender = isOutgoing and "You" or (m.sender == "developer" and (m.senderName .. " ✓ (Developer)") or m.senderName)

            if m.msgType == "voice" then
              local playVoiceBtn = Button(activity)
              playVoiceBtn.setText(displaySender .. ": Play Voice Message")
              playVoiceBtn.setTextColor(Color.WHITE)
              playVoiceBtn.setBackgroundColor(isOutgoing and Color.parseColor("#005C4B") or Color.parseColor("#202C33"))
              playVoiceBtn.setPadding(24, 16, 24, 16)
              playVoiceBtn.onClick = function()
                local tempPlayFile = cacheDir .. "/chat_msg_" .. tostring(idx) .. ".3gp"
                if decodeBase64ToFile(m.content, tempPlayFile) then
                  playAudioFile(tempPlayFile, nil, function()
                    playVoiceBtn.setText(displaySender .. ": Play Voice Message")
                  end)
                  playVoiceBtn.setText(displaySender .. ": Playing Voice...")
                else
                  Toast.makeText(activity, "Unable to play voice message.", Toast.LENGTH_SHORT).show()
                end
              end
              rowWrapper.addView(playVoiceBtn)
            else
              local unifiedBubbleTv = TextView(activity)
              unifiedBubbleTv.setText(displaySender .. ": " .. m.content)
              unifiedBubbleTv.setTextColor(Color.WHITE)
              unifiedBubbleTv.setTextSize(14)
              unifiedBubbleTv.setBackgroundColor(isOutgoing and Color.parseColor("#005C4B") or Color.parseColor("#202C33"))
              unifiedBubbleTv.setPadding(22, 14, 22, 14)
              rowWrapper.addView(unifiedBubbleTv)
            end

            chatMessagesContainer.addView(rowWrapper)
          end

          chatMessagesScroll.post(Runnable{
            run = function()
              chatMessagesScroll.fullScroll(View.FOCUS_DOWN)
            end
          })
        end
      })
    end
  }).start()
end

-- Send Text or Voice Message to Firebase
local function sendMessageToFirebase(targetUserId, msgType, contentData)
  local senderDisplay = tostring(registered_user_name or ""):gsub("^%s*(.-)%s*$", "%1")
  if senderDisplay == "" then
    Toast.makeText(activity, "Please register your name first.", Toast.LENGTH_SHORT).show()
    return
  end

  playChatSoundEffect(SOUND_SEND_PATH)
  btnChatAction.setEnabled(false)
  if msgType == "voice" then
    btnChatAction.setText("Sending Voice...")
  end

  local senderRole = (activeChatMode == "admin") and "developer" or "user"

  Thread(Runnable{
    run = function()
      local payloadObj = JSONObject()
      payloadObj.put("sender", senderRole)
      payloadObj.put("senderName", senderDisplay)
      payloadObj.put("type", msgType)
      payloadObj.put("content", contentData)
      payloadObj.put("timestamp", os.time())

      local ok, _, errInfo = firebaseRequest("POST", "/messages/" .. targetUserId, payloadObj.toString())
      if ok then
        if senderRole == "developer" then
          firebaseRequest("PATCH", "/users/" .. targetUserId, '{"unreadForUser":1,"lastUpdated":' .. tostring(os.time()) .. '}')
        else
          firebaseRequest("PATCH", "/users/" .. targetUserId, string.format('{"name":"%s","verified":%s,"unreadForAdmin":1,"lastUpdated":%d}', escapeJson(senderDisplay), tostring(isVerifiedDeveloperName(senderDisplay)), os.time()))
        end
      end

      activity.runOnUiThread(Runnable{
        run = function()
          btnChatAction.setEnabled(true)
          btnChatAction.setText("Record Voice")
          btnChatAction.setBackgroundColor(Color.parseColor("#00A884"))
          if ok then
            chatInputBox.setText("")
            loadChatMessages(targetUserId, false)
          else
            Toast.makeText(activity, "Send failed (" .. tostring(errInfo) .. "). Check network.", Toast.LENGTH_LONG).show()
          end
        end
      })
    end
  }).start()
end

-- Finish Recording & Send Voice Note Helper
local function stopAndSendVoiceRecording()
  if not is_recording_voice then return end
  is_recording_voice = false
  recordTimerHandler.removeCallbacksAndMessages(nil)

  chatInputBox.setEnabled(true)
  chatInputBox.setHint("Type a message...")
  btnChatAction.setText("Encoding...")
  btnChatAction.setBackgroundColor(Color.parseColor("#00A884"))

  local stopOk = pcall(function()
    if mediaRecorder then
      mediaRecorder.stop()
      mediaRecorder.reset()
      mediaRecorder.release()
      mediaRecorder = nil
    end
  end)

  if not stopOk then
    btnChatAction.setText("Record Voice")
    Toast.makeText(activity, "Recording stopped too early.", Toast.LENGTH_SHORT).show()
    return
  end

  Handler(Looper.getMainLooper()).postDelayed(Runnable{
    run = function()
      local recFile = File(current_record_path)
      if recFile.exists() and recFile.length() > 30 then
        local b64Audio = encodeFileToBase64(current_record_path)
        if b64Audio ~= "" then
          sendMessageToFirebase(activeChatTargetUserId, "voice", b64Audio)
        else
          btnChatAction.setText("Record Voice")
          Toast.makeText(activity, "Failed to encode voice audio.", Toast.LENGTH_SHORT).show()
        end
      else
        btnChatAction.setText("Record Voice")
        Toast.makeText(activity, "Voice recording empty or too short.", Toast.LENGTH_SHORT).show()
      end
    end
  }, 200)
end

-- 45-Second Recording Timer Runnable
local recordTickRunnable
recordTickRunnable = Runnable{
  run = function()
    if not is_recording_voice then return end
    recording_seconds = recording_seconds + 1
    if recording_seconds >= 45 then
      Toast.makeText(activity, "45s limit reached. Sending voice message...", Toast.LENGTH_SHORT).show()
      stopAndSendVoiceRecording()
    else
      btnChatAction.setText("Stop & Send (" .. tostring(recording_seconds) .. "s/45s)")
      recordTimerHandler.postDelayed(recordTickRunnable, 1000)
    end
  end
}

-- Bottom-Right WhatsApp Action Button (Send Text OR Record/Send Voice up to 45s)
btnChatAction.onClick = function()
  local typed = tostring(chatInputBox.text):gsub("^%s*(.-)%s*$", "%1")

  if typed ~= "" and not is_recording_voice then
    sendMessageToFirebase(activeChatTargetUserId, "text", typed)
    return
  end

  if not is_recording_voice then
    local recFile = File(current_record_path)
    if recFile.exists() then recFile.delete() end

    local recOk, recErr = pcall(function()
      if mediaRecorder then
        pcall(function() mediaRecorder.reset() end)
        pcall(function() mediaRecorder.release() end)
        mediaRecorder = nil
      end
      mediaRecorder = MediaRecorder()
      mediaRecorder.setAudioSource(MediaRecorder.AudioSource.MIC)
      mediaRecorder.setOutputFormat(MediaRecorder.OutputFormat.THREE_GPP)
      mediaRecorder.setAudioEncoder(MediaRecorder.AudioEncoder.AMR_NB)
      mediaRecorder.setAudioSamplingRate(8000)
      mediaRecorder.setAudioEncodingBitRate(12200)
      mediaRecorder.setMaxDuration(45000)
      mediaRecorder.setOutputFile(current_record_path)
      mediaRecorder.prepare()
      mediaRecorder.start()
    end)

    if recOk then
      is_recording_voice = true
      recording_seconds = 0
      chatInputBox.setEnabled(false)
      chatInputBox.setHint("Recording voice (max 45s)...")
      btnChatAction.setText("Stop & Send (0s/45s)")
      btnChatAction.setBackgroundColor(Color.parseColor("#B71C1C"))
      recordTimerHandler.postDelayed(recordTickRunnable, 1000)
      Toast.makeText(activity, "Recording started (45s max)...", Toast.LENGTH_SHORT).show()
    else
      Toast.makeText(activity, "Mic error: " .. tostring(recErr), Toast.LENGTH_LONG).show()
    end
  else
    stopAndSendVoiceRecording()
  end
end

btnOpenDevMessage.onClick = function()
  ensureUserRegistered(function()
    activeChatMode = "user"
    activeChatTargetUserId = device_user_id
    lastLoadedMsgCount = 0
    chatHeaderSubtitle.setText("Ibrahim Ansari ✓ (Developer)")
    showSection(devChatSection)
    loadChatMessages(activeChatTargetUserId, true)
  end)
end

btnRefreshChat.onClick = function()
  loadChatMessages(activeChatTargetUserId, true)
end

-- ================= ADMIN PANEL: ONLY REAL REGISTERED USERS =================
local function openAdminUsersManager()
  Toast.makeText(activity, "Loading registered users...", Toast.LENGTH_SHORT).show()
  Thread(Runnable{
    run = function()
      local ok, resp = firebaseRequest("GET", "/users", nil)
      local userItems = {}
      local displayLabels = {}

      if ok and resp ~= "" and resp ~= "null" then
        pcall(function()
          local rootObj = JSONObject(resp)
          local keysIter = rootObj.keys()
          while keysIter.hasNext() do
            local uid = tostring(keysIter.next())
            local uObj = rootObj.getJSONObject(uid)
            local uName = tostring(uObj.optString("name", "")):gsub("^%s*(.-)%s*$", "%1")
            if uName ~= "" and string.lower(uName) ~= "unknown user" and uName ~= "null" then
              local isVer = isVerifiedDeveloperName(uName)
              local unread = uObj.optInt("unreadForAdmin", 0)
              local label = uName .. (isVer and " ✓" or "") .. (unread > 0 and " [NEW MESSAGE]" or "")
              table.insert(userItems, {uid = uid, name = uName, unread = unread})
              table.insert(displayLabels, label)
            end
          end
        end)
      end

      activity.runOnUiThread(Runnable{
        run = function()
          if #userItems == 0 then
            Toast.makeText(activity, "No registered users found yet.", Toast.LENGTH_SHORT).show()
            return
          end

          AlertDialog.Builder(activity)
            .setTitle("Registered Users (" .. tostring(#userItems) .. ")")
            .setItems(displayLabels, DialogInterface.OnClickListener{
              onClick = function(d, which)
                local chosen = userItems[which + 1]
                activeChatMode = "admin"
                activeChatTargetUserId = chosen.uid
                lastLoadedMsgCount = 0
                chatHeaderSubtitle.setText("Chatting with: " .. chosen.name)
                showSection(devChatSection)
                loadChatMessages(chosen.uid, true)
              end
            })
            .setNegativeButton("Close", nil)
            .show()
        end
      })
    end
  }).start()
end

local function promptAdminPinAndOpen()
  local pinInput = EditText(activity)
  pinInput.setHint("Enter Developer PIN")
  pinInput.setSingleLine(true)
  pinInput.setInputType(InputType.TYPE_CLASS_NUMBER)

  AlertDialog.Builder(activity)
    .setTitle("Developer Verification")
    .setMessage("Enter Admin PIN to access user messages:")
    .setView(pinInput)
    .setPositiveButton("Unlock", DialogInterface.OnClickListener{
      onClick = function(d, w)
        local enteredPin = tostring(pinInput.text):gsub("%s+", "")
        if enteredPin == ADMIN_PIN then
          openAdminUsersManager()
        else
          Toast.makeText(activity, "Incorrect PIN!", Toast.LENGTH_SHORT).show()
        end
      end
    })
    .setNegativeButton("Cancel", nil)
    .show()
end

-- ================= SETTINGS & CREDITS =================
btnOpenSettings.onClick = function()
  local isVerifiedUser = isVerifiedDeveloperName(registered_user_name)
  local options = {
    "Load All Official Cartesia Voices (Auto-Update List)",
    "API Key Manager (Test & Save)",
    "Get API Key (Cartesia Playground)",
    "Change Display Name",
    "About",
    "Send Feedback"
  }
  if isVerifiedUser then
    table.insert(options, 1, "View Users & Verified (Admin)")
  end

  AlertDialog.Builder(activity)
    .setTitle("Settings")
    .setItems(options, DialogInterface.OnClickListener{
      onClick = function(dialog, which)
        local selectedLabel = options[which + 1]

        if selectedLabel == "View Users & Verified (Admin)" and isVerifiedUser then
          promptAdminPinAndOpen()

        elseif selectedLabel == "Load All Official Cartesia Voices (Auto-Update List)" then
          fetchOfficialVoicesFromCartesia()

        elseif selectedLabel == "API Key Manager (Test & Save)" then
          local container = LinearLayout(activity)
          container.setOrientation(LinearLayout.VERTICAL)
          container.setPadding(40, 20, 40, 10)

          local apiInput = EditText(activity)
          apiInput.setHint("Paste custom Cartesia API key (optional)")
          apiInput.setText(custom_api_key)
          container.addView(apiInput)

          local testResultText = TextView(activity)
          testResultText.setText("Built-in Primary + Backup Auto-Fallback active.")
          testResultText.setPadding(0, 12, 0, 12)
          container.addView(testResultText)

          local btnTestApi = Button(activity)
          btnTestApi.setText("Test API Key")
          container.addView(btnTestApi)

          btnTestApi.onClick = function()
            local keyToTest = tostring(apiInput.text):gsub("%s+", "")
            if keyToTest == "" then keyToTest = API_KEYS_POOL[1] end
            testResultText.setText("Testing API key...")
            btnTestApi.setEnabled(false)

            Thread(Runnable{
              run = function()
                local statusMsg = ""
                pcall(function()
                  local urlObj = URL("https://api.cartesia.ai/voices?limit=10")
                  local conn = urlObj.openConnection()
                  conn.setRequestMethod("GET")
                  conn.setRequestProperty("Authorization", "Bearer " .. keyToTest)
                  conn.setRequestProperty("Cartesia-Version", "2024-11-13")
                  conn.setConnectTimeout(10000)
                  local code = conn.getResponseCode()
                  if code == 200 then
                    statusMsg = "API Key is WORKING!"
                  else
                    statusMsg = "API Key Failed (HTTP " .. tostring(code) .. ")"
                  end
                  conn.disconnect()
                end)

                activity.runOnUiThread(Runnable{
                  run = function()
                    btnTestApi.setEnabled(true)
                    testResultText.setText(statusMsg)
                    Toast.makeText(activity, statusMsg, Toast.LENGTH_SHORT).show()
                  end
                })
              end
            }).start()
          end

          AlertDialog.Builder(activity)
            .setTitle("API Key Manager")
            .setView(container)
            .setPositiveButton("Save", DialogInterface.OnClickListener{
              onClick = function(d, w)
                local newKey = tostring(apiInput.text):gsub("%s+", "")
                custom_api_key = newKey
                prefs.edit().putString("custom_api_key", newKey).apply()
                Toast.makeText(activity, "API settings saved!", Toast.LENGTH_SHORT).show()
              end
            })
            .setNegativeButton("Cancel", nil)
            .show()

        elseif selectedLabel == "Get API Key (Cartesia Playground)" then
          activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://play.cartesia.ai")))

        elseif selectedLabel == "Change Display Name" then
          local renameBox = EditText(activity)
          renameBox.setText(registered_user_name)
          AlertDialog.Builder(activity)
            .setTitle("Update Your Name")
            .setView(renameBox)
            .setPositiveButton("Save", DialogInterface.OnClickListener{
              onClick = function(d, w)
                local n = tostring(renameBox.text):gsub("^%s*(.-)%s*$", "%1")
                if n ~= "" then
                  registered_user_name = n
                  prefs.edit().putString("registered_user_name", n).apply()
                  updateHomeUserBadge()
                  syncUserProfileToFirebase(n)
                  Toast.makeText(activity, "Name updated to: " .. n, Toast.LENGTH_SHORT).show()
                end
              end
            })
            .setNegativeButton("Cancel", nil)
            .show()

        elseif selectedLabel == "About" then
          AlertDialog.Builder(activity)
            .setTitle("About")
            .setMessage(
              "App Name: BTP Voice Studio\n" ..
              "Version: " .. effective_current_version .. "\n" ..
              "Organization: Blind Power\n" ..
              "API Key Provider: Bhanu Pratap\n\n" ..
              "Features:\n" ..
              "1. Unique Voice to Audio: Auto language detection, 13 SSML emotions, original voice sample preview, and live official voice loader.\n" ..
              "2. Podcast Mode: Multi-speaker dialogue generator and MP3 merger with pinned generate bar.\n" ..
              "3. Custom Voice ID Studio: Paste any Cartesia Voice ID directly.\n" ..
              "4. Voice Library: Automatic offline backup of all generated audios.\n" ..
              "5. Direct Developer Message: Text & 45s voice chat with verified developer support."
            )
            .setPositiveButton("OK", nil)
            .show()

        elseif selectedLabel == "Send Feedback" then
          local phoneNumber = "917481878723"
          local feedbackMsg = "Hello Ibrahim Ansari, I want to give feedback regarding the BTP Voice Studio app."
          local waUrl = "https://api.whatsapp.com/send?phone=" .. phoneNumber .. "&text=" .. URLEncoder.encode(feedbackMsg, "UTF-8")
          pcall(function()
            activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(waUrl)))
          end)
        end
      end
    })
    .show()
end

btnOpenCredits.onClick = function()
  AlertDialog.Builder(activity)
    .setTitle("Credits")
    .setMessage(
      "Developed by:\nIbrahim Ansari\n\n" ..
      "API Key Provided by:\nBhanu Pratap\n\n" ..
      "Thanks for using BTP Voice Studio!\n\n" ..
      "© 2026 Ibrahim Ansari. All Rights Reserved."
    )
    .setPositiveButton("Close", nil)
    .show()
end

function onDestroy()
  is_recording_voice = false
  recordTimerHandler.removeCallbacksAndMessages(nil)
  pcall(function()
    if mediaPlayer then mediaPlayer.release() end
    if sfxPlayer then sfxPlayer.release() end
    if statusTts then statusTts.shutdown() end
    if mediaRecorder then mediaRecorder.release() end
  end)
end
