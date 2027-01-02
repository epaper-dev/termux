## Version Numbers

- Every merge into the main branch raises the version number of a software: the last part by itself (3.0.1 to 3.0.2), the middle one for a new
  function that people notice (3.1.0), the first one for a rebuild or when something old stops working (4.0.0). Other branches count nothing.
- Set this up at the very beginning of a new project: https://github.com/yurijde/versioning. When an existing one lacks it, ask once whether to
  set it up.
- Before a large change or a new function is merged into the main branch, ask which part goes up, then set the label `version:patch`,
  `version:minor` or `version:major`. Do not decide it yourself.
