// The addon's files, embedded into the executable at build time. Keep this list in step with
// Familiar.toc; a test compares them.
import auras from "../../../addon/Familiar/Auras.lua" with { type: "text" };
import bank from "../../../addon/Familiar/Bank.lua" with { type: "text" };
import bells from "../../../addon/Familiar/Bells.lua" with { type: "text" };
import chat from "../../../addon/Familiar/Chat.lua" with { type: "text" };
import codec from "../../../addon/Familiar/Codec.lua" with { type: "text" };
import collect from "../../../addon/Familiar/Collect.lua" with { type: "text" };
import familiar from "../../../addon/Familiar/Familiar.lua" with {
	type: "text",
};
import toc from "../../../addon/Familiar/Familiar.toc" with { type: "text" };
import lane from "../../../addon/Familiar/Lane.lua" with { type: "text" };
import links from "../../../addon/Familiar/Links.lua" with { type: "text" };
import style from "../../../addon/Familiar/Style.lua" with { type: "text" };
import tasks from "../../../addon/Familiar/Tasks.lua" with { type: "text" };
import transport from "../../../addon/Familiar/Transport.lua" with {
	type: "text",
};

export const TOC = toc;

export const FILES: Record<string, string> = {
	"Codec.lua": codec,
	"Tasks.lua": tasks,
	"Lane.lua": lane,
	"Bells.lua": bells,
	"Bank.lua": bank,
	"Transport.lua": transport,
	"Links.lua": links,
	"Style.lua": style,
	"Collect.lua": collect,
	"Auras.lua": auras,
	"Chat.lua": chat,
	"Familiar.lua": familiar,
};
