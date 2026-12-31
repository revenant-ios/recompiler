set_project("recompiler-armv7")
set_xmakever("3.1.3")

local toolchain = "5d9843199b8333c4df96713db9b4fa2957df3ac9"
add_repositories("toolchain-index https://github.com/revenant-ios/toolchain.git main")
add_addons("toolchain " .. toolchain)

function revenant_toolchain_recipes()
    return "installed"
end

set_config("apple_minimum", "6.0")
includes("@addon/toolchain/toolchain", "@addon/toolchain/apple-ios")

add_repositories("revenant https://github.com/revenant-ios/revenant.git main")
add_requires("revenant@swift-runtime 6.4.0", {alias = "swift-runtime"})

target("runtime")
    set_kind("phony")
    set_default(false)
    add_packages("swift-runtime")
target_end()
