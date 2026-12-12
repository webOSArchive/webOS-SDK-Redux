/* jshint node: true */
/*
  Enyo's build tools (deploy.js, minifier/minify.js, minifier/lessc.js) need a few npm packages,
  listed in tools/package.json and tools/minifier/package.json. This repository commits them in
  node_modules, but a copy may leave them out: webOS SDK Redux's Windows installers do, because
  their deepest paths pass Windows' 260-character limit. When any is missing, this installs them
  with npm before the tool goes on, so the tools work either way.
*/
var fs = require("fs"),
	path = require("path"),
	child = require("child_process");

var dirs = [__dirname, path.join(__dirname, "minifier")];

module.exports = function ensureDeps() {
	dirs.forEach(function(dir) {
		var pkg = JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8"));
		var missing = Object.keys(pkg.dependencies || {}).filter(function(name) {
			return !fs.existsSync(path.join(dir, "node_modules", name, "package.json"));
		});
		if (!missing.length) {
			return;
		}
		// stderr, so that nothing lands in a tool's own output
		console.error("Enyo's build tools need " + missing.join(", ") + ": running npm install in " + dir);
		try {
			child.execSync("npm install --no-audit --no-fund --no-package-lock --loglevel=error",
				{cwd: dir, stdio: ["ignore", 2, 2]});
		} catch (e) {
			console.error("npm install failed in " + dir + ".\n" +
				"Install Node.js with npm, then run \"npm install\" there yourself. It needs write access:\n" +
				"for a copy under Program Files, use an Administrator prompt, or copy Enyo into your app.");
			process.exit(1);
		}
	});
};
