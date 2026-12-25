/* Flux Compute infer.wasm: tiny linear text classifier step for the worker.
 *
 * The JavaScript side hashes tokens into a dense feature vector (feat),
 * copies the cached model weights into weights(), and calls linear(n).
 * The host Python worker computes the same dot product; see jobops.py.
 */
#define MAX_FEATURES 4096

static float feat[MAX_FEATURES];
static float weights[MAX_FEATURES];

__attribute__((export_name("feat_ptr"))) unsigned int feat_ptr(void) {
  return (unsigned int)(unsigned long)feat;
}

__attribute__((export_name("weights_ptr"))) unsigned int weights_ptr(void) {
  return (unsigned int)(unsigned long)weights;
}

__attribute__((export_name("max_features"))) int max_features(void) {
  return MAX_FEATURES;
}

__attribute__((export_name("linear"))) float linear(int n) {
  float sum = 0.0f;
  int i;
  if (n < 0) n = 0;
  if (n > MAX_FEATURES) n = MAX_FEATURES;
  for (i = 0; i < n; i++) sum += feat[i] * weights[i];
  return sum;
}
