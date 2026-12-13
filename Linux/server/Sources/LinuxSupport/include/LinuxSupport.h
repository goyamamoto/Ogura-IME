#ifndef OGURA_LINUX_SUPPORT_H
#define OGURA_LINUX_SUPPORT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The reading judge: an ONNX model that takes token ids and their mask and gives a score
typedef struct ogura_judge ogura_judge;

/// Opens the model at `path`, run by `threads` threads of the processor. NULL when it cannot be opened
ogura_judge *ogura_judge_open(const char *path, int threads);
/// The model's output `output` ("score", or "score_alone" of the capital head) for `count` token ids. False when the
/// model cannot score them
bool ogura_judge_score(ogura_judge *judge, const int64_t *ids, size_t count, const char *output, float *score);
/// Whether the model has the output `output`
bool ogura_judge_has_output(ogura_judge *judge, const char *output);
void ogura_judge_close(ogura_judge *judge);

/// Loads llama.cpp's libraries for the processor and the GPU from `directory`, when llama.cpp keeps them in libraries of
/// their own. `gpu` false leaves the GPU's out. Returns the number of devices llama.cpp then has, -1 without llama.cpp
int ogura_load_backends(const char *directory, bool gpu);
/// The name of the device `index`, NULL past the last
const char *ogura_backend_device_name(int index);

/// llama.cpp writes nothing of what it does
void ogura_silence_llama(void);

/// Keeps this process and what it starts from making connections other than Unix sockets (and from io_uring, which could
/// make them another way). Cannot be undone. False when the system refuses. On Windows not available yet: always false
bool ogura_forbid_network(void);

/// Chooses how many threads llama.cpp runs the models with: no more than `most`, each with a fast core of its own. Keeps
/// this process to their processors and one more. To be called before the process has other threads, which keep to them
/// too, and before llama.cpp's libraries are loaded, which read the number from the environment (OMP_THREAD_LIMIT, which
/// stays as it is when it is there). Returns the number, -1 when the processors cannot be told. On Windows the cores are
/// those of the fastest kind (the highest efficiency class), and the process keeps all its processors
int ogura_choose_threads(int most);

#ifdef _WIN32
/// Whether the program at the other end of the named pipe `pipe` (a connected server end, a HANDLE) runs as the user this
/// process runs as. False when it cannot be told
bool ogura_pipe_client_is_same_user(void *pipe);

/// The SID of the user this process runs as, as text (S-1-5-21-…), into `text` of `size` bytes. False when it cannot be
/// told or does not fit
bool ogura_user_sid(char *text, size_t size);
#else
/// The user at the other end of a Unix socket, -1 when it cannot be told
int64_t ogura_peer_user(int socket);
#endif

#ifdef __cplusplus
}
#endif
#endif
