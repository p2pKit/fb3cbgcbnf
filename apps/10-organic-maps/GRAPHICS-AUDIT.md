# Organic Maps — Graphics API & Native Dependency Audit

Pinned revision `389c466cf6c90d229cf2256b011a822fe6f36cee`. Everything here is source-derived;
runtime behaviour is **not** claimed, because no `.app` could be built (see `REPORT.md`).

## 1. Backend selection (iOS)

`libs/drape/drape_global.hpp:17-19` defines `OMIM_METAL_AVAILABLE` for every `__APPLE__` target, so
the Metal backend is compiled into the iOS app unconditionally.

`iphone/Maps/Core/MapRendering/EAGLView.mm` chooses at runtime:

1. read the persisted setting `PreferredGraphicsAPI` (`libs/map/framework.cpp:2982`);
2. if it is `Metal`, call `MTLCreateSystemDefaultDevice()` (line 48); a non-nil device selects
   `dp::ApiVersion::Metal` and the view's layer class becomes `CAMetalLayer` (line 71);
3. otherwise create an `EAGLContext` with `kEAGLRenderingAPIOpenGLES3` (line 56) and use
   `CAEAGLLayer` + `iosOGLContextFactory`;
4. if neither works the app trips `CHECK(false, ("OpenGL ES3 is not supported"))`.

The Metal context is `MetalContextFactory` (`MetalContextFactory.mm`), which drives
`CAMetalLayer.nextDrawable`, `MTLDevice`, a draw context and an upload context.

## 2. Metal API surface actually used

Extracted from `libs/drape/metal/*.{mm,hpp}` and `libs/shaders/*.mm`:

| Area | API used | Notes |
|---|---|---|
| Device / queue | `MTLDevice`, `MTLCommandQueue`, `MTLCommandBuffer` | `MTLCreateSystemDefaultDevice`, `newCommandQueue` |
| Drawables | `CAMetalLayer`, `nextDrawable`, `presentDrawable` | Swapchain path |
| Render pass | `MTLRenderPassDescriptor`, color + depth + stencil attachments, `MTLLoadAction*`, `MTLStoreAction*` | No MSAA/sample-count usage found |
| Pipelines | `MTLRenderPipelineDescriptor`, `MTLRenderPipelineState`, `MTLDepthStencilDescriptor/State`, `MTLSamplerDescriptor/State` | Blending (`MTLBlendFactorSourceAlpha` etc.), cull/winding |
| Geometry | `MTLBuffer` (`newBufferWithBytes:length:options:`), `MTLVertexDescriptor`, `MTLIndexTypeUInt` | Vertex/fragment `[[stage_in]]` |
| Textures | `MTLTextureDescriptor`, `MTLTexture` (`replaceRegion`, blit), `MTLPixelFormat*` | RGBA/depth formats |
| Programs | `MTLLibrary`, `MTLFunction`, `newLibraryWithFile:` | Loads `shaders_metal.metallib` from the main bundle |
| Feature probing | `supportsFeatureSet:` over `MTLFeatureSet_iOS_GPUFamily1_v1 … 5_v1` | Only affects the renderer-name log string |

Not used: argument buffers/`MTLArgumentEncoder`, `MTLHeap`, indirect command buffers, tile
(tile-shader) pipelines, tessellation, ray tracing, `MTLSharedEvent`, compute encoders, Metal
Performance Shaders, `MTKView`. This is a conservative, immediate-mode renderer.

## 3. Shader inventory

- **14 Metal shaders** in `libs/shaders/Metal` (`map`, `route`, `shapes`, `text`, `traffic`,
  `transit`, `smaa`, `tile_background`, `system`, `screen_quad`, `gui`, `debug_rect`, `arrow3d`,
  plus the shared `shaders_lib`).
- **92 GLSL shaders** in `libs/shaders/GL`, preprocessed at build time by
  `gl_shaders_preprocessor.py` (embedded as strings; compiled at runtime by the GLES driver).
- Metal language features observed: `[[stage_in]]` (98), `[[buffer(n)]]`, `[[texture(n)]]`,
  `[[sampler(n)]]`, `[[position]]`, `[[attribute(n)]]`, `[[color(n)]]`, `[[depth(...)]]`,
  `[[vertex_id]]`, `[[instance_id]]`. No argument buffers, no function constants declared as
  `[[function_constant]]` in the shader sources, no `[[stitchable]]`.

## 4. The hard build-time dependency: Apple's Metal compiler

The app does not compile Metal at runtime. `libs/shaders/metal_program_pool.mm:224-226` loads a
**precompiled** library:

```objc
NSString * libPath = [[NSBundle mainBundle] pathForResource:@"shaders_metal" ofType:@"metallib"];
m_library = [m_device newLibraryWithFile:libPath error:&error];
```

The library is produced by a dedicated Xcode target with product type
`com.apple.product-type.metal-library` (`xcode/shaders/shaders.xcodeproj/project.pbxproj:450-463`),
and embedded into the app bundle by the `OMaps` target (`shaders_metal.metallib` in CopyFiles).
Upstream CI explicitly installs Apple's Metal toolchain before building
(`.github/workflows/ios-check.yaml:70-76`: `xcodebuild -downloadComponent MetalToolchain`,
then `xcrun metal -v`).

Why the pinned Linux platform cannot satisfy this today:

1. **No Metal front end in xtool.** A case-insensitive search of the pinned `xtool`
   (`4af76c88`) sources and docs finds **zero** occurrences of `metal`, `metallib` or an AIR/AGX
   compiler. Its CLI exposes only `setup`, `auth`, `sdk`, `new`, `dev`, `ds`, `devices`, `install`,
   `uninstall`, `launch` (`Sources/XToolSupport/XTool.swift:20-50`), with builds carried out by
   SwiftPM.
2. **The slim SDK intentionally drops Xcode's tool binaries.** `xtool sdk install --slim` copies only
   `Toolchains/XcodeDefault.xctoolchain/usr/lib/{swift,swift_static,clang}` plus
   `Platforms/{iPhoneOS,iPhoneSimulator,MacOSX}.platform/{Info.plist,Developer/SDKs,Developer/Library/Frameworks,Developer/Library/PrivateFrameworks,Developer/usr/lib}`
   (`Sources/XToolSupport/SDKBuilder.swift`, `SDKEntry.wanted`). `usr/bin` — the only location of
   `metal` and `metallib` — is not in that allow-list.
3. **Metal is not open source.** Even a full (non-slim) Xcode payload would provide Mach-O
   `metal`/`metallib` binaries built for macOS; there is no supported Linux execution path for them,
   and Apple distributes the Metal toolchain as a separately downloadable component.

Consequence: an Organic Maps iOS build requires a **graphics toolchain the pinned platform does not
provide**. This is a capability gap, not a bug in the app, and it cannot be worked around without
modifying the app or substituting a shader compiler (both forbidden).

**Upstream status.** The `pre/2.x` branch (`4f542c6d`, `2.0.0-beta.2`) has an initial Metal-on-Linux
path that installs Apple's *Windows* Metal Developer Tools and runs `metal.exe` under Wine;
provisioning is manual, not integrated with `xtool sdk install`, and not covered by CI. The gap is
tracked in <https://github.com/ios-linux/xtool/issues/15>.

**Empirically confirmed (run `47728515010`).** On the pinned central runner the decrypted Xcode 27.2
store, the slim SDK and `PATH` contain no `metal`, `metallib` or `xcrun`, and `xtool metal-toolchain`
does not exist. The same run proves the native path works: C++23/ObjC++ compile and `ld64.lld` link to
arm64 simulator Mach-O, and a CMake iOS build produces `libprobe.a`. Evidence:
`evidence/phase-b-empirical/metal-probe.txt`, `native-probe.txt`, `cmake-probe.txt`.

**Build-path confirmation (run `47735810792`).** `x86sim dev setup swiftbuild` + `xcodebuild
-workspace xcode/omim.xcworkspace -scheme OMaps` compiled every target and stopped only at
`CompileMetalFile`, with `error: unable to spawn process 'metal' (No such file or directory)`.
**This is now resolved and verified**: with `x86sim dev setup metal` + PR #104 prefix locking, the
build compiled 13 `.air` files and linked `shaders_metal.metallib`
(`evidence/phase-b-empirical/run-47964655915/metal-success-excerpt.txt`). The build now stops later in
`ibtool` on a XIB color-space form, a resource-compiler gap. Earlier log:
`evidence/phase-b-empirical/run-47735810792/`.

## 5. Runtime translation path (informational, untested)

The pinned `x86sim 0b82626e6` / `metal2vulkan e6a538c6b` executes Metal over Vulkan. Its own
documentation (`docs/METAL.md`) claims render pipeline states, vertex descriptors, blending,
depth/stencil, textures, IOSurfaces and `newLibraryWithFile` (metallib parsing) are implemented, and
that Apple's own Maps app renders with Metal under it. Organic Maps' API surface is a subset of that
feature set, but two risks remain and **cannot be evaluated without a build**:

- the translator must parse the AIR version emitted by the Xcode 27.2 Metal compiler;
- `[[stage_in]]` pipelines with Organic Maps' vertex descriptors and combined depth/stencil state
  must translate to valid SPIR-V.

## 6. OpenGL ES fallback (informational)

If `MTLCreateSystemDefaultDevice()` returns nil, Organic Maps runs the OpenGL ES 3 backend
(`CAEAGLLayer`, `CVOpenGLESTextureCache` in `libs/drape/hw_texture_ios.mm`, runtime-compiled GLSL).
`x86sim`'s SDK coverage suite exercises `EAGLContext(api: .openGLES3)`, so the API exists, but the
pinned platform documents Metal-over-Vulkan, not a GLES driver guarantee. Forcing this path would
also require pre-setting the app's `PreferredGraphicsAPI` preference, i.e. testing a non-default
configuration. It is recorded as a possible contingency, not a qualification result.

## 7. Native build dependencies (all source-built)

23 git submodules (`.gitmodules`): `expat`, `glm`, `icu` (full ICU), `freetype` (Organic Maps fork),
`googletest`, `pugixml`, `gflags`, `fast_obj`, `harfbuzz`, `utfcpp`, `glfw`, `imgui`,
`CMake-MetalShaderSupport`, `glaze`, `fast_float`, `BLAKE3`, `zlib-ng`, `minizip-ng`,
`boost_headers`, `Vulkan-Headers`, plus `tools/osmctools`, `tools/kothic`, `tools/python/twine`.

No prebuilt binary frameworks are vendored: the app links **30 in-tree static libraries**
(`libbase.a`, `libcoding.a`, `libdrape.a`, `libdrape_frontend.a`, `libicu.a`, `libharfbuzz.a`,
`libfreetype.a`, `libmap.a`, `librouting.a`, `libsearch.a`, `libstorage.a`, `libshaders.a`, …)
plus `Chart.framework`, `CoreApi.framework`, three Apple frameworks referenced explicitly and the
rest auto-linked through modules (MetalKit/Metal are imported as modules).

## 8. Verdict

| Question | Answer |
|---|---|
| Does the app use a graphics API the platform cannot execute? | Metal is executed through `metal2vulkan`; API surface looks compatible but is unverified. OpenGL ES is only a fallback. |
| Does the app need a graphics toolchain the platform cannot provide? | **Yes — Apple's Metal shader compiler (`metal`/`metallib`) is required at build time and is absent from the pinned xtool/Xcode-slim baseline.** |
| Is there any in-repo alternative (precompiled metallib, GLES-only target)? | No. `shaders_metal.metallib` is a generated product; the GLES backend still requires the same app build. |
