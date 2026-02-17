# Check and install required packages
suppressPackageStartupMessages({
    if (!require("Cardinal")) stop("Cardinal package is not installed.")
    if (!require("nat")) stop("nat package is not installed.")
    if (!require("optparse")) stop("optparse package is not installed.")
})

# --- Custom NRRD Writer ---
write_nrrd_safe <- function(x, path, header = NULL, dtype = "float") {
    info <- list(
        float = list(str = "float", size = 4),
        uint16 = list(str = "uint16", size = 2),
        ushort = list(str = "uint16", size = 2),
        double = list(str = "double", size = 8)
    )[[dtype]]
    
    if (is.null(info)) stop("Unsupported dtype: ", dtype)
    con <- file(path, "wb")
    on.exit(close(con))
    to_bin <- function(s) writeBin(charToRaw(s), con)
    to_bin("NRRD0004\n")
    to_bin(paste0("type: ", info$str, "\n"))
    to_bin(paste0("dimension: ", length(dim(x)), "\n"))
    to_bin(paste0("sizes: ", paste(dim(x), collapse = " "), "\n"))
    to_bin("encoding: raw\n")
    to_bin("endian: little\n")
    if (!is.null(header)) {
        for (n in names(header)) {
            val <- gsub("[\r\n]", " ", as.character(header[[n]]))
            if (length(val) > 0) to_bin(paste0(n, ":= ", val, "\n"))
        }
    }
    to_bin("\n")
    data_vec <- as.vector(x)
    if (info$size == 2) {
        writeBin(as.integer(pmax(0, pmin(65535, data_vec))), con, size = 2)
    } else if (info$size == 4) {
        writeBin(as.numeric(data_vec), con, size = 4)
    } else {
        writeBin(as.numeric(data_vec), con, size = 8)
    }
}

# --- Argument Parsing ---
option_list <- list(
    optparse::make_option("--input", type="character", help="Path to input .nrrd directory"),
    optparse::make_option("--labels", type="character", help="Path to labels .nrrd file"),
    optparse::make_option("--output", type="character", help="Path for output .nrrd file"),
    optparse::make_option("--s", type="double", default=0, help="Sparsity threshold"),
    optparse::make_option("--r", type="double", default=1, help="Smoothing radius")
)
parser <- optparse::OptionParser(option_list=option_list)
args <- optparse::parse_args(parser)
if (is.null(args$input) || is.null(args$labels) || is.null(args$output)) stop("Missing required arguments")

# --- Configuration ---
input_dir <- args$input
label_file <- args$labels
output_file <- args$output
s_sparsity <- args$s
r_radius <- args$r

# --- 1. Read Data ---
nrrd_files <- list.files(input_dir, pattern = "\\.nrrd$", full.names = TRUE)
if (length(nrrd_files) == 0) stop("No .nrrd files found")

feature_names <- tools::file_path_sans_ext(basename(nrrd_files))
mz_values <- suppressWarnings(as.numeric(feature_names))
if (any(is.na(mz_values))) {
    mz_values <- seq_along(nrrd_files)
}

first_img <- nat::read.nrrd(nrrd_files[1])
input_dims <- dim(first_img)
full_header <- attr(first_img, "header")

# Field extraction
get_header_val <- function(h, key) {
  if (is.null(h)) return(NULL)
  if (!is.null(names(h)) && key %in% names(h)) return(h[[key]])
  line <- grep(paste0("^", key, ":"), h, value = TRUE)
  if (length(line) > 0) sub(paste0("^", key, ":\\s*"), "", line[1]) else NULL
}
header_fields <- c("space", "space directions", "space origin", "kinds")
output_header <- list()
for (f in header_fields) {
  val <- get_header_val(full_header, f)
  if (!is.null(val)) output_header[[f]] <- val
}

x_dim <- input_dims[1]; y_dim <- input_dims[2]
z_dim <- if(length(input_dims) >= 3) input_dims[3] else 1L
n_pixels <- x_dim * y_dim * z_dim
matrix_data <- matrix(NA_real_, nrow = length(nrrd_files), ncol = n_pixels)

message("Loading intensity data from ", length(nrrd_files), " files...")
for (i in seq_along(nrrd_files)) {
    matrix_data[i,] <- as.vector(nat::read.nrrd(nrrd_files[i]))
}

matrix_data[is.na(matrix_data)] <- 0
set.seed(42)
matrix_data <- matrix_data + matrix(rnorm(length(matrix_data), sd = 1e-6), nrow = nrow(matrix_data))

# --- 2. Labels ---
label_img <- nat::read.nrrd(label_file)
label_vec <- as.vector(label_img)
label_vec[label_vec == 0] <- NA
y_labels <- as.factor(label_vec)

# --- 3. Run Analysis ---
message("Converting to MSImagingExperiment...")
mse <- MSImagingExperiment(imageData = ImageArrayList(matrix_data),
                           featureData = MassDataFrame(mz = mz_values, names = feature_names),
                           pixelData = PositionDataFrame(expand.grid(x = 1:x_dim, y = 1:y_dim, z = 1:z_dim)))

message("Running spatialShrunkenCentroids...")
ssc <- spatialShrunkenCentroids(mse, y = y_labels, r = r_radius, s = s_sparsity, weights = "adaptive")

# --- 4. Save Results ---
message("Saving results...")
final_header <- output_header
final_header$Cardinal_Method <- "spatialShrunkenCentroids"
final_header$Cardinal_SSC_r <- as.character(r_radius)
final_header$Cardinal_SSC_s <- as.character(s_sparsity)
final_header$Cardinal_SSC_AIC <- as.character(round(AIC(ssc), 2))
final_header$Cardinal_SSC_BIC <- as.character(round(BIC(ssc), 1))

# Robustly handle statistics (can be list in older Cardinal)
stats_vec <- unlist(ssc$statistic)
final_header$Cardinal_SSC_Sparsity <- as.character(round(mean(stats_vec == 0), 4))
final_header$Cardinal_SSC_DateTime <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")

out_dims <- c(x_dim, y_dim, z_dim)
# Robustly handle classes (can be list in older Cardinal)
predicted_classes <- unlist(ssc$class)
write_nrrd_safe(array(as.integer(predicted_classes), dim = out_dims), output_file, header = final_header, dtype = "uint16")

# Robustly handle probabilities (can be list in older Cardinal)
probs <- ssc$probability
if (is.list(probs)) {
    probs <- do.call(cbind, probs)
}

for (cl in colnames(probs)) {
    write_nrrd_safe(array(probs[, cl], dim = out_dims), 
                   file.path(dirname(output_file), paste0("probabilities_cluster_", cl, ".nrrd")), 
                   header = final_header, dtype = "float")
}

# C. Importance CSV
message("Saving importance.csv...")
importance_df <- topFeatures(ssc, n = Inf)
# Replace 'mz' column with string identifiers to match volcanoDocker style
importance_df$mz <- feature_names[match(importance_df$mz, mz_values)]
write.csv(importance_df, file.path(dirname(output_file), "importance.csv"), row.names = FALSE)
message("Done!")
