/* pcm handle and params block shared by the harness and the ALSA stub */
typedef struct { int fd; int frame_bytes; } pm_pcm;
typedef struct { unsigned rate; int fmt; unsigned ch; } pm_params;
