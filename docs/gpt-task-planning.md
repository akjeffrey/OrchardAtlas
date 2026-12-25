# Plan tasks and projects with GPT

Open **GPT template** in Add task or Add project. **GPT & clipboard** in Tasks and Projects opens the same screen.

1. Tap **Copy GPT template**. Paste it into a new chat and add your request. For example, “Plan a four-week irrigation upgrade starting next Monday. Create a project for the installation, separate dated tasks for each stage, and a pressure check every two weeks afterward. Remind me one day before the installation.”
2. To use existing work, choose **Export selected**. Selections persist across the Tasks and Projects filters. Check **Include GPT template** to get the prompt and data together. Exports include notes, links and target IDs. Review the text before sharing it. The optional **Copy orchard target list** copies names and IDs for matching plants, crops, sections and classifications.
3. Copy the JSON response. Choose **Paste & review** or paste into the response box and tap **Review text**. Correct any errors, then review the dates, targets and number of entries. Tap an item's icon to change its type. Check or uncheck items to include them.
4. Tap **Create selected**. Existing records stay unchanged. A matching title, target, type and start date may cause an item to start unchecked. If a save fails, the screen shows progress and lets you retry remaining items.

## Scheduling

- Set startDate and optional endDate to local calendar dates in YYYY-MM-DD format. An end date is the last day of each occurrence. It does not stop a repeating series.
- repeat accepts none, daily, weekly, monthly or yearly. repeatEvery is a whole number from 1 to 365. For example, weekly with repeatEvery set to 2 repeats every other week. Older records default to 1.
- For a sequence with an end, ask for separate one-time items with numbered titles and specific dates. These are independent entries. Changing one date does not move later work.
- reminderDays accepts up to ten offsets between 0 and 365. Zero means 9 AM on the start date. Reminders require notification permission. Past notification times are skipped.
- Import accepts up to 100 definitions and 2,000 initially expanded entries per batch. Repeats starting in the past can generate multiple entries. Use the next intended start date for ongoing work.

## Built-in assistant

The AI Assistant tab can request up to five suggestions using a separately billed OpenAI API key. Use **Review as a batch** on a multi-item reply, then **Review text**. Suggestions may need target IDs or edits before saving. Only send orchard context when you want to share it. Keep API keys out of prompts and exported records.
