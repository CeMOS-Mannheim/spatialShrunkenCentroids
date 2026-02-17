# Base image matching R 4.3 (Bioconductor 3.18)
FROM bioconductor/bioconductor_docker:RELEASE_3_18

# Install system dependencies
RUN apt-get update && apt-get install -y \
    libgl1-mesa-dev \
    libglu1-mesa-dev \
    && rm -rf /var/lib/apt/lists/*

# Install R packages
RUN R -e "BiocManager::install('Cardinal')"
RUN R -e "install.packages(c('nat', 'optparse'), repos='http://cran.rstudio.com/')"

# Setup working directory
WORKDIR /app

# Copy logic
COPY run_shrunken_centroids.R /app/run_shrunken_centroids.R

# Entrypoint
ENTRYPOINT ["Rscript", "run_shrunken_centroids.R"]
