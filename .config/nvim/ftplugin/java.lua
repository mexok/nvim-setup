local bundles = {
    vim.fn.glob("~/.local/share/nvim/mason/share/java-debug-adapter/com.microsoft.java.debug.plugin-*.jar")
}
vim.list_extend(bundles, vim.split(vim.fn.glob("~/.local/share/nvim/mason/share/java-test/*.jar", 1), "\n"))
-- an unmatched glob yields "", which jdtls would try to load as a bundle
bundles = vim.tbl_filter(function(jar) return jar ~= "" end, bundles)

-- resolve from the buffer, not the cwd, so the workspace stays the same no
-- matter which directory nvim was started in
local root_dir = require('jdtls.setup').find_root({'mvnw', 'gradlew', '.git'}, vim.api.nvim_buf_get_name(0))
    or vim.fn.getcwd()
local project_name = vim.fn.fnamemodify(root_dir, ':p:h:t')
local home_dir = os.getenv("HOME")
local workspace_dir = home_dir..'/.local/workspace/'..project_name

-- jdtls ships one equinox configuration per platform; config_win has no _arm variant
local uname = vim.uv.os_uname()
local jdtls_os = ({ Darwin = 'mac', Windows_NT = 'win' })[uname.sysname] or 'linux'
local jdtls_arch = (uname.machine == 'arm64' or uname.machine == 'aarch64') and '_arm' or ''
local jdtls_config = 'config_'..jdtls_os..(jdtls_os == 'win' and '' or jdtls_arch)

-- main class discovery runs on the server's job queue, so a slow/under-sized
-- server is what makes `dap.continue()` time out on multi-module builds
local config = {
    cmd = {
        'java',
        '-Declipse.application=org.eclipse.jdt.ls.core.id1',
        '-Dosgi.bundles.defaultStartLevel=4',
        '-Declipse.product=org.eclipse.jdt.ls.core.product',
        '-Dlog.protocol=true',
        '-Dlog.level=ALL',
        '-Dsun.zip.disableMemoryMapping=true',
        '-javaagent:'..home_dir..'/.local/share/nvim/mason/packages/jdtls/lombok.jar',
        '-XX:+UseParallelGC',
        '-XX:GCTimeRatio=4',
        '-XX:AdaptiveSizePolicyWeight=90',
        '-Xms100m',
        '-Xmx3g',
        '--add-modules=ALL-SYSTEM',
        '--add-opens', 'java.base/java.util=ALL-UNNAMED',
        '--add-opens', 'java.base/java.lang=ALL-UNNAMED',
        '-jar', vim.fn.glob("~/.local/share/nvim/mason/packages/jdtls/plugins/org.eclipse.equinox.launcher_*.jar"),
        '-configuration', home_dir..'/.local/share/nvim/mason/packages/jdtls/'..jdtls_config,
        '-data', workspace_dir
    },
    root_dir = root_dir,
    init_options = {
        settings = {
            java = {
                autobuild = {
                    enabled = true
                },
                completion = {
                    maxResults = 0
                },
                configuration = {
                    -- pick up pom.xml changes without a manual :JdtUpdateConfig
                    updateBuildConfiguration = "automatic",
                },
                maven = {
                    downloadSources = true
                },
            },
        },
        bundles = bundles
    },
}

-- nvim-jdtls asks the server for main classes on every `dap.continue()` and
-- gives up after a hard-coded 2s ("Discovering main classes took too long").
-- Resolving them once when the server is ready drops that provider entirely and
-- caches the launch configs in dap.configurations.java.
local dap_configs_done = false
config.handlers = {
    ['language/status'] = function(_, result)
        if result.message then
            vim.api.nvim_command(string.format(':echohl Function | echo "%s" | echohl None',
                string.sub(result.message, 1, vim.v.echospace)))
        end
        if result.type == "ServiceReady" and not dap_configs_done then
            dap_configs_done = true
            require('jdtls.dap').setup_dap_main_class_configs({
                on_ready = function()
                    local n = #(require('dap').configurations.java or {})
                    vim.notify('jdtls: '..n..' java debug configurations ready', vim.log.levels.INFO)
                end,
            })
        end
    end,
}

require('jdtls').start_or_attach(config, {
    dap = { hotcodereplace = 'auto' },
})
