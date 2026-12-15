#include "dcimgui.h"

// Wrapper: construct ImTextureRef from ImTextureID
ImTextureRef zterm_textureRefFromID(ImTextureID tex_id) {
    ImTextureRef ref;
    ref._TexData = NULL;
    ref._TexID = tex_id;
    return ref;
}
