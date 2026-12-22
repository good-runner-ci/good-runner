const fs = require('fs');
fs.appendFileSync(process.env.GITHUB_OUTPUT, `result=${process.env.INPUT_VALUE}\n`);
