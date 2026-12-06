#define _GNU_SOURCE
#include <link.h>
#include <stdio.h>

struct probe_result {
	unsigned int entries;
	unsigned int null_names;
};

static int inspect_object(struct dl_phdr_info *info, size_t size, void *opaque)
{
	struct probe_result *result = opaque;
	(void)size;
	result->entries++;
	if (info->dlpi_name == NULL)
		result->null_names++;
	return 0;
}

int main(void)
{
	struct probe_result result = {0, 0};
	dl_iterate_phdr(inspect_object, &result);
	printf("dl_iterate_phdr entries=%u null_names=%u\n",
	       result.entries, result.null_names);
	return result.entries == 0 ? 1 : 0;
}
