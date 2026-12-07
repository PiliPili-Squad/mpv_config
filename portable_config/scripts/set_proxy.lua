local mp = require 'mp'

local function pwshexec(command)
    local ret = mp.command_native({
        name = "subprocess",
        args = {"powershell", "-NoProfile", "-Command", command},
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true
    })
    
    return (ret.status == 0 and not ret.killed_by_us and ret.stdout ~= "") 
        and (ret.stdout:gsub("^%s*(.-)%s*$", "%1"):gsub("\r\n$", "")) 
        or ""
end

mp.command_native_async({name='ignore'}, function()
    -- 获取代理并一次性检查设置
    local proxy = pwshexec([[
        $settings = Get-ItemProperty -Path 'Registry::HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        if ($settings.ProxyEnable -eq 1 -and $settings.ProxyServer -match '(\w+\.?)*:\d+') {
            $matches[0]
        }
    ]])
    
    if proxy ~= "" then
        proxy = "http://" .. proxy
        
        -- 设置http-proxy
        if mp.get_property("http-proxy") == "" then
            mp.set_property("http-proxy", proxy)
            mp.msg.info("Auto set http-proxy: " .. proxy)
        end
        
        -- 设置youtube-dl代理
        local raw_options = mp.get_property_native("options/ytdl-raw-options")
        if not raw_options["proxy"] or raw_options["proxy"] == "" then
            raw_options["proxy"] = proxy
            mp.set_property_native("options/ytdl-raw-options", raw_options)
        end
    end
end)