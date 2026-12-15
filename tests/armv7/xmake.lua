set_project("recompiler-armv7")
set_xmakever("3.1.3")

local toolchain = "40ab235746474293937c129f000cf6394b0af851"
add_repositories("toolchain-index https://github.com/revenant-ios/toolchain.git main")
add_addons("toolchain " .. toolchain)
includes("@addon/toolchain/apple-ios")

add_repositories("revenant https://github.com/revenant-ios/revenant.git main")
add_requires("revenant@swift-runtime 6.4.0", {alias = "swift-runtime"})

target("runtime")
    set_kind("phony")
    set_default(false)
    add_packages("swift-runtime")
target_end()
