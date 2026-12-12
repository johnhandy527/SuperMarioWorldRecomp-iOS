#import "SMWMetalRenderer.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

static CAMetalLayer *s_layer;
static id<MTLDevice> s_device;
static id<MTLCommandQueue> s_queue;
static id<MTLRenderPipelineState> s_pipeline;
static id<MTLTexture> s_texture;
static int s_width, s_height;

static BOOL SMWCreatePipeline(void) {
  if (!s_layer || !s_device || !s_layer.pixelFormat) return NO;
  NSError *error = nil;
  NSString *source =
    @"#include <metal_stdlib>\n"
     @"using namespace metal;\n"
     @"struct VOut { float4 position [[position]]; float2 uv; };\n"
     @"vertex VOut smw_vertex(uint id [[vertex_id]]) {\n"
     @"  constexpr float2 p[3] = {float2(-1,-1),float2(3,-1),float2(-1,3)};\n"
     @"  constexpr float2 t[3] = {float2(0,1),float2(2,1),float2(0,-1)};\n"
     @"  VOut o; o.position=float4(p[id],0,1); o.uv=t[id]; return o; }\n"
     @"fragment float4 smw_fragment(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {\n"
     @"  constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::nearest);\n"
     @"  float4 color = tex.sample(s,in.uv); return float4(color.rgb,1.0); }\n";
  id<MTLLibrary> library = [s_device newLibraryWithSource:source options:nil error:&error];
  if (!library) return NO;
  MTLRenderPipelineDescriptor *descriptor = [MTLRenderPipelineDescriptor new];
  descriptor.vertexFunction = [library newFunctionWithName:@"smw_vertex"];
  descriptor.fragmentFunction = [library newFunctionWithName:@"smw_fragment"];
  if (!descriptor.vertexFunction || !descriptor.fragmentFunction) return NO;
  descriptor.colorAttachments[0].pixelFormat = s_layer.pixelFormat;
  s_pipeline = [s_device newRenderPipelineStateWithDescriptor:descriptor error:&error];
  if (!s_queue) s_queue = [s_device newCommandQueue];
  return s_pipeline != nil && s_queue != nil;
}

void smw_ios_metal_renderer_set_layer(void *metal_layer) {
  s_layer = (__bridge CAMetalLayer *)metal_layer;
  s_device = s_layer.device ?: MTLCreateSystemDefaultDevice();
  s_queue = nil;
  s_pipeline = nil;
  s_texture = nil;
  s_width = s_height = 0;
  if (!s_layer || !s_device) return;
  s_layer.device = s_device;
  s_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  s_layer.framebufferOnly = YES;
  s_queue = [s_device newCommandQueue];
  (void)SMWCreatePipeline();
}

void smw_ios_metal_renderer_present(const unsigned char *pixels,
                                    int width, int height, size_t pitch) {
  if (!pixels || width <= 0 || height <= 0 || pitch < (size_t)width * 4 ||
      !s_layer || !s_device || !s_queue) return;
  @autoreleasepool {
    if (!s_pipeline && !SMWCreatePipeline()) return;
    if (!s_texture || s_width != width || s_height != height) {
      MTLTextureDescriptor *td = [MTLTextureDescriptor
          texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
          width:width height:height mipmapped:NO];
      td.usage = MTLTextureUsageShaderRead;
      s_texture = [s_device newTextureWithDescriptor:td];
      if (!s_texture) return;
      s_width = width; s_height = height;
    }
    [s_texture replaceRegion:MTLRegionMake2D(0, 0, width, height)
                 mipmapLevel:0 withBytes:pixels bytesPerRow:pitch];

    id<CAMetalDrawable> drawable = [s_layer nextDrawable];
    if (!drawable || drawable.texture.width == 0 || drawable.texture.height == 0) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor new];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> command = [s_queue commandBuffer];
    if (!command) return;
    id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:pass];
    if (!encoder) return;
    [encoder setRenderPipelineState:s_pipeline];
    double sourceAspect = (double)width / (double)height;
    double targetAspect = (double)drawable.texture.width / (double)drawable.texture.height;
    MTLViewport viewport = {0, 0, (double)drawable.texture.width, (double)drawable.texture.height, 0, 1};
    if (targetAspect > sourceAspect) {
      viewport.width = viewport.height * sourceAspect;
      viewport.originX = ((double)drawable.texture.width - viewport.width) * 0.5;
    } else {
      viewport.height = viewport.width / sourceAspect;
      viewport.originY = ((double)drawable.texture.height - viewport.height) * 0.5;
    }
    [encoder setViewport:viewport];
    [encoder setFragmentTexture:s_texture atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder endEncoding];
    [command presentDrawable:drawable];
    [command commit];
  }
}

void smw_ios_metal_renderer_shutdown(void) {
  s_texture = nil; s_pipeline = nil; s_queue = nil;
  s_layer = nil; s_device = nil; s_width = s_height = 0;
}
