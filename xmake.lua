set_project("recompiler")
set_xmakever("3.1.3")

add_rules("mode.release", "mode.debug")
add_rules("plugin.compile_commands.autoupdate", {outputdir = "build"})
set_defaultmode("release")
set_policy("package.requires_lock", true)

local toolchain = "40ab235746474293937c129f000cf6394b0af851"
add_repositories("toolchain-index https://github.com/revenant-ios/toolchain.git main")
add_addons("toolchain " .. toolchain)
includes("@addon/toolchain/toolchain")

option("tests", {type = "string", default = "host", values = {"host", "device"}, showmenu = true,
                 description = "Which tests are declared: host, the default, is what a host can run once the packages are installed; device adds the tests that need a device or firmware."})

add_repositories("revenant https://github.com/revenant-ios/revenant.git main")

local host = {plat = "macosx", arch = "arm64"}
local llvm = "23.1.4"
add_requires("xmake-repo@llvm " .. llvm, {alias = "llvm"})
add_requires("xmake-repo@zstd v1.5.7", {alias = "zstd", configs = {shared = false}})
add_requires("revenant@rellume 2026.09.10", table.join(host, {alias = "rellume", configs = {llvm = llvm}}))
add_requires("revenant@farmdec 2022.02.08", table.join(host, {alias = "farmdec"}))
add_requires("revenant@blocksruntime 2017.10.27", table.join(host, {alias = "blocksruntime"}))
add_requireconfs("**.m4", {version = "1.4.21", system = false})
add_requires("toolchain@iphoneos-sdk 26.2", {alias = "iphoneos-sdk"})
add_requires("toolchain@ld64 956.6", {alias = "ld64"})
add_requires("toolchain@ldid", {alias = "ldid"})
add_requires("toolchain@iphoneos-firmware 6.0+iPod4.1", {alias = "iphoneos-firmware-armv7-6.0", host = true})

local llvm_components = {"core", "irreader", "bitwriter", "object", "passes", "analysis", "transformutils", "instcombine", "scalaropts", "support"}

rule("recompiler.llvm")
    on_config(function (target)
        local project = import("core.project.project")
        local llvm = target:pkg("llvm")
        if llvm then
            local prefix = llvm:installdir()
            local config = path.join(prefix, "bin", "llvm-config")
            target:toolchain("llvm"):config_set("bindir", path.join(prefix, "bin"))
            target:add("sysincludedirs", path.join(prefix, "include"))
            target:add("rpathdirs", path.join(prefix, "lib"))
            for _, file in ipairs(os.iorunv(config, table.join({"--link-static", "--libfiles"}, llvm_components)):trim():split("%s+")) do
                target:add("ldflags", file, {force = true})
            end
            for _, flag in ipairs(os.iorunv(config, {"--link-static", "--system-libs"}):trim():split("%s+")) do
                if flag:startswith("-l") then
                    target:add("ldflags", flag, {force = true})
                elseif path.filename(flag) ~= "libzstd.a" then
                    raise("unexpected llvm-config system library %s", flag)
                end
            end
            for _, pkg in pairs(project.required_packages()) do
                if pkg:name() == "zstd" then
                    target:add("ldflags", path.join(pkg:installdir(), "lib", "libzstd.a"), {force = true})
                end
            end
            target:set("recompiler.llvm.linked", true)
            target:add("ldflags", "-fuse-ld=lld")
            target:add("shflags", "-fuse-ld=lld")
        end
        target:add("defines", "_GNU_SOURCE", "__STDC_CONSTANT_MACROS", "__STDC_FORMAT_MACROS", "__STDC_LIMIT_MACROS")
        target:add("cxxflags", "-fno-rtti")
    end)
rule_end()

set_plat("macosx")
set_arch("arm64")

target("xlate")
    set_kind("binary")
    set_languages("c++20")
    set_toolchains("llvm@llvm")
    add_rules("recompiler.llvm")
    add_files("src/xlate/xlate.cpp", "src/xlate/macho.cpp", "src/xlate/objc.cpp", "src/xlate/exports.cpp", "src/xlate/tsd_scan.cpp", "src/xlate/unwind.cpp", "src/xlate/typeinfo.cpp", "src/xlate/flagflow.cpp")
    add_includedirs("include")
    add_packages("llvm")
    on_config(function (target)
        local project = import("core.project.project")
        for _, pkg in pairs(project.required_packages()) do
            if pkg:name() == "rellume" then
                target:add("rpathdirs", path.join(pkg:installdir(), "lib"))
                target:add("sysincludedirs", path.join(pkg:installdir(), "include"), path.join(pkg:installdir(), "include", "rellume"))
                target:add("ldflags", path.join(pkg:installdir(), "lib", "librellume.dylib"), {force = true})
            elseif pkg:name() == "farmdec" then
                target:add("sysincludedirs", path.join(pkg:installdir(), "include"))
                target:add("ldflags", path.join(pkg:installdir(), "lib", "libfarmdec.a"), {force = true})
            end
        end
    end)

target("xlgen")
    set_kind("binary")
    set_languages("c++20")
    set_toolchains("llvm@llvm")
    add_rules("recompiler.llvm")
    add_files("src/xlate/xlgen.cpp")
    add_packages("llvm")
    on_config(function (target)
        target:add("ldflags", path.join(target:pkg("llvm"):installdir(), "lib", "libclang-cpp.dylib"), {force = true})
    end)

rule("recompiler.translated")
    on_build(function (target)
        local script = import(path.basename(target:values("recompiler.script")), {rootdir = path.join(target:scriptdir(), path.directory(target:values("recompiler.script"))), anonymous = true})
        script(path.join(target:targetdir(), target:name()))
    end)
rule_end()

target("recompiler_devtime")
    set_kind("phony")
    set_default(false)
    add_deps("xlate", "xlgen")
    add_packages("blocksruntime", "iphoneos-sdk", "ld64", "ldid")
    add_rules("recompiler.translated")
    set_values("recompiler.script", "tools/perf/build.lua")
target_end()

local function corpus_runner(host_only)
    return function (target, opt)
        local name = path.filename(opt.name)
        local check = import("check", {rootdir = path.join(target:scriptdir(), "tests", name), anonymous = true})
        local passed, errors = true, nil
        try {
            function () check(path.join(target:autogendir(), "tests", name), {host_only = host_only}) end,
            catch { function (raised) passed, errors = false, raised end }
        }
        if not passed then
            local text = type(errors) == "table" and (errors.errors or errors.stderr or errors.stdout) or errors
            text = tostring(text or ""):trim()
            if #text == 0 then
                text = "the check raised an error with no text: a program it ran for its output ended with a failure status and wrote nothing"
            end
            opt.errors = text
            print("%s: %s", opt.name, text)
        end
        return passed
    end
end

target("recompiler_corpus")
    set_kind("phony")
    set_default(false)
    add_deps("xlate", "xlgen")
    add_packages("blocksruntime", "iphoneos-sdk", "ld64", "ldid")
    add_tests("jumptable", "tsdscan", "tsdguard", "int128", "weakimport", "lse", "llsc", "crypto", "objectsplit", "segmentlimit", "absolutes", "rebasetag", "flagflow", "proxytable", "sharedtable", "statsthreads", "recaptchahelper", "sjljorder")
    on_test(corpus_runner(true))
target_end()

if get_config("tests") == "device" then
    target("recompiler_firmware")
        set_kind("phony")
        set_default(false)
        set_group("device")
        add_deps("xlate", "xlgen")
        add_packages("blocksruntime", "iphoneos-sdk", "ld64", "ldid")
        add_tests("library", "exceptions", "libexceptions", "hostbridges", "libcxxexceptions", "llscpair", "switchtail", "tailcalls", "systemclasses")
        on_test(corpus_runner(true))
    target_end()

    target("recompiler_device")
        set_kind("phony")
        set_default(false)
        set_group("device")
        add_deps("xlate", "xlgen")
        add_packages("blocksruntime", "iphoneos-sdk", "ld64", "ldid")
        add_tests("classpair", "ordinal", "exceptions", "libexceptions", "libcxxexceptions", "hostbridges")
        on_test(corpus_runner(false))
    target_end()
end
