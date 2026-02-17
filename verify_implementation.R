# Mock data generation for verification
# Custom NRRD writer for compatibility with Niivue and nat::read.nrrd
write_nrrd_safe <- function(x, path, dtype = "float") {
    info <- list(
        float = list(str = "float", size = 4),
        uint16 = list(str = "uint16", size = 2),
        ushort = list(str = "uint16", size = 2)
    )[[dtype]]
    
    con <- file(path, "wb")
    on.exit(close(con))
    
    writeBin(charToRaw("NRRD0004\n"), con)
    writeBin(charToRaw(paste0("type: ", info$str, "\n")), con)
    writeBin(charToRaw(paste0("dimension: ", length(dim(x)), "\n")), con)
    writeBin(charToRaw(paste0("sizes: ", paste(dim(x), collapse = " "), "\n")), con)
    writeBin(charToRaw("encoding: raw\n"), con)
    writeBin(charToRaw("endian: little\n"), con)
    writeBin(charToRaw("\n"), con)
    
    data_vec <- as.vector(x)
    if (info$size == 2) {
        writeBin(as.integer(pmax(0, pmin(65535, data_vec))), con, size = 2)
    } else {
        writeBin(as.numeric(data_vec), con, size = 4)
    }
}

# CLEAN START
if (dir.exists("test_input")) unlink("test_input", recursive = TRUE)
dir.create("test_input", showWarnings = FALSE)

# Create 3 mockup ion images with REALISTIC m/z values in filenames
mz_test <- c(760.58, 801.45, 885.55)
set.seed(42)
for (i in seq_along(mz_test)) {
  img <- array(runif(100), dim = c(10, 10, 1))
  write_nrrd_safe(img, file.path("test_input", paste0(mz_test[i], ".nrrd")), dtype = "float")
}

# Label mask: 2 clusters
mask <- array(0L, dim = c(10, 10, 1))
mask[1:5, , 1] <- 1L
mask[6:10, , 1] <- 2L
write_nrrd_safe(mask, "test_labels.nrrd", dtype = "uint16")

message("Mock data created. running run_shrunken_centroids.R...")

# Run the script with s=0.2 to get some importance stats
system("Rscript run_shrunken_centroids.R --input test_input --labels test_labels.nrrd --output test_results.nrrd --s 0.2 --r 1")

# Check outputs
if (file.exists("test_results.nrrd")) {
    message("SUCCESS: test_results.nrrd created.")
} else {
    stop("FAILURE: test_results.nrrd not created.")
}

if (file.exists("importance.csv")) {
    imp <- read.csv("importance.csv")
    message("\nFirst few rows of importance.csv:")
    print(head(imp))
    
    # Check if the mz column contains our realistic values as strings
    if (any(as.character(imp$mz) %in% as.character(mz_test))) {
        message("\nSUCCESS: Realistic feature identifiers found in importance.csv!")
    } else {
        warning("\nFeature identifiers not found in importance.csv. Checked column 'mz'.")
    }
}
