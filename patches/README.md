# v8js patches

`scripts/install-v8js.sh` applies every `*.patch` here (in name order) on top
of the pinned `V8JS_REF` checkout, for all PHP versions.

| Patch | Why | Drop when |
| ----- | --- | --------- |
| `v8js-php86.patch` | PHP 8.6 removed the `XtOffsetOf` macro and the `zval_dtor` alias. Replaces them with `offsetof` and `zval_ptr_dtor_nogc`, which behave identically on 8.4/8.5. | Upstream phpv8/v8js ships an equivalent fix and `V8JS_REF` is bumped past it (`git apply` will then fail the build). |
