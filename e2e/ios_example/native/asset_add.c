// Stand-in for a pub package's native-assets dylib (the shape `objective_c`
// ships). The Dart side never calls it in this example — what is under test is
// that the dylib reaches the app bundle in the layout the engine's `dlopen`
// can actually resolve.
int asset_add(int a, int b) { return a + b; }
