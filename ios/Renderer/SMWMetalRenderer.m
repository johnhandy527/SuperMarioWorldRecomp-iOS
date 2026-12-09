#import "SMWMetalRenderer.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static CAMetalLayer *s_layer;
static id<MTLDevice> s_device;
static id<MTLCommandQueue> s_queue;
static id<MTLRenderPipelineState> s_pipeline;
static id<MTLTexture> s_texture;
static int s_width, s_height;

static int s_ghost_x[2], s_ghost_y[2], s_ghost_count;
static int s_staff_ghost_style;
static uint8_t *s_composited_pixels;
static size_t s_composited_capacity;

/* Compact 16x32 pixel-art runner silhouette, tinted at low alpha. */
static const uint16_t s_ghost_mask[32] = {
  0x07e0,0x0ff0,0x1ff8,0x1ff8,0x0ff0,0x0ff0,0x07e0,0x03c0,
  0x0ff0,0x1ff8,0x3ffc,0x7ffe,0x3ffc,0x1ff8,0x1ff8,0x1ff8,
  0x1ff8,0x1ff8,0x1ff8,0x1ff8,0x1ff8,0x300c,0x300c,0x300c,
  0x300c,0x300c,0x300c,0x300c,0x300c,0x700e,0x700e,0x700e
};

void smw_ios_metal_renderer_set_staff_ghost_style(int is_staff) {
  s_staff_ghost_style = is_staff != 0;
}

void smw_ios_metal_renderer_set_ghosts(int x1, int y1, int x2, int y2,
                                       int player_count) {
  s_ghost_count = player_count < 0 ? 0 : (player_count > 2 ? 2 : player_count);
  s_ghost_x[0] = x1; s_ghost_y[0] = y1;
  s_ghost_x[1] = x2; s_ghost_y[1] = y2;
}

static const unsigned char *SMWCompositeGhosts(const unsigned char *pixels,
    int width, int height, size_t pitch) {
  if (!s_ghost_count || width <= 0 || height <= 0) return pixels;
  size_t required = pitch * (size_t)height;
  if (required > s_composited_capacity) {
    uint8_t *replacement = realloc(s_composited_pixels, required);
    if (!replacement) return pixels;
    s_composited_pixels = replacement;
    s_composited_capacity = required;
  }
  memcpy(s_composited_pixels, pixels, required);
  for (int player = 0; player < s_ghost_count; ++player) {
    const unsigned char tint_b = s_staff_ghost_style ? 80 : (player == 0 ? 255 : 220);
    const unsigned char tint_g = s_staff_ghost_style ? 210 : (player == 0 ? 235 : 110);
    const unsigned char tint_r = s_staff_ghost_style ? 255 : (player == 0 ? 105 : 255);
    const unsigned alpha = 112;
    for (int sy = 0; sy < 32; ++sy) {
      int dy = s_ghost_y[player] + sy;
      if (dy < 0 || dy >= height) continue;
      uint16_t row = s_ghost_mask[sy];
      for (int sx = 0; sx < 16; ++sx) {
        if (!(row & (uint16_t)(1u << (15 - sx)))) continue;
        int dx = s_ghost_x[player] + sx;
        if (dx < 0 || dx >= width) continue;
        unsigned char *dst = s_composited_pixels + (size_t)dy * pitch + (size_t)dx * 4u;
        dst[0] = (unsigned char)((dst[0] * (255u-alpha) + tint_b * alpha) / 255u);
        dst[1] = (unsigned char)((dst[1] * (255u-alpha) + tint_g * alpha) / 255u);
        dst[2] = (unsigned char)((dst[2] * (255u-alpha) + tint_r * alpha) / 255u);
        dst[3] = 255;
      }
    }
  }
  return s_composited_pixels;
}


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
     @"  return tex.sample(s,in.uv); }\n";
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
                 mipmapLevel:0 withBytes:SMWCompositeGhosts(pixels, width, height, pitch) bytesPerRow:pitch];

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
  s_ghost_count = 0; s_staff_ghost_style = 0;
  free(s_composited_pixels); s_composited_pixels = NULL; s_composited_capacity = 0;
}
